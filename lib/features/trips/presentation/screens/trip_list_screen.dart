import 'dart:async';

import '../../../../core/widgets/motion.dart';

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/money.dart';
import '../../../../core/notifications/notification_providers.dart';
import '../../../../core/notifications/notifications_sheet.dart';
import '../../../../core/theme_provider.dart';
import '../../../../core/widgets/responsive_center.dart';
import '../../../../core/widgets/traveler_avatar.dart';
import '../../../../data/providers.dart';
import '../../../sync/presentation/widgets/join_trip_dialog.dart';
import '../../domain/trip_model.dart';
import '../../services/demo_data_seeder.dart';
import '../widgets/trip_clone_dialog.dart';
import '../widgets/trip_cover_picker.dart';

/// Home screen showing the list of trips.
class TripListScreen extends ConsumerStatefulWidget {
  const TripListScreen({super.key});

  @override
  ConsumerState<TripListScreen> createState() => _TripListScreenState();
}

class _TripListScreenState extends ConsumerState<TripListScreen> {
  final TextEditingController _searchController = TextEditingController();
  String _searchQuery = '';
  String _statusFilter = 'all'; // 'all', 'upcoming', 'active', 'completed'

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  String _classifyStatus(TripWithDetails trip) {
    if (trip.isCompleted) return 'completed';
    if (trip.startDate != null) {
      final now = DateTime.now();
      final today = DateTime(now.year, now.month, now.day);
      final start = DateTime(
        trip.startDate!.year,
        trip.startDate!.month,
        trip.startDate!.day,
      );
      if (start.isAfter(today)) return 'upcoming';
    }
    return 'active';
  }

  List<TripWithDetails> _applyFilters(List<TripWithDetails> trips) {
    final q = _searchQuery.trim().toLowerCase();
    return trips.where((trip) {
      if (_statusFilter != 'all' && _classifyStatus(trip) != _statusFilter) {
        return false;
      }
      if (q.isEmpty) return true;
      final inName = trip.name.toLowerCase().contains(q);
      final inDest = (trip.destination ?? '').toLowerCase().contains(q);
      final inTraveler = trip.travelers.any(
        (t) => t.name.toLowerCase().contains(q),
      );
      return inName || inDest || inTraveler;
    }).toList();
  }

  Future<void> _confirmDelete(
    BuildContext context,
    WidgetRef ref,
    TripWithDetails trip,
  ) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete trip?'),
        content: Text(
          'Are you sure you want to delete "${trip.name}"? '
          'This will permanently remove the trip and all its expenses.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(tripRepositoryProvider).deleteTrip(trip.id);
      if (context.mounted) {
        ScaffoldMessenger.of(context)
            .showSnackBar(SnackBar(content: Text('Deleted "${trip.name}"')));
      }
    }
  }

  void _handlePlanTrip(BuildContext context) {
    unawaited(context.push('/trips/new'));
  }

  Future<void> _handleJoinTrip(BuildContext context, WidgetRef ref) async {
    if (!context.mounted) return;
    await showDialog<TripWithDetails>(
      context: context,
      builder: (_) => const JoinTripDialog(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tripsAsync = ref.watch(tripsStreamProvider);
    final notifications = ref.watch(globalNotificationsProvider);
    final themeMode = ref.watch(appThemeModeProvider);
    final theme = Theme.of(context);

    final (themeIcon, themeTooltip) = switch (themeMode) {
      ThemeMode.light => (
        Icons.light_mode_outlined,
        'Theme: Light (tap for Dark)',
      ),
      ThemeMode.dark => (
        Icons.dark_mode_outlined,
        'Theme: Dark (tap for System)',
      ),
      ThemeMode.system => (
        Icons.brightness_auto_outlined,
        'Theme: System (tap for Light)',
      ),
    };

    return Scaffold(
      appBar: AppBar(
        title: const Text('YeeTrip'),
        actions: [
          IconButton(
            key: const Key('friend_balances_btn'),
            tooltip: 'Friends & balances',
            icon: const Icon(Icons.people_alt_outlined),
            onPressed: () => context.push('/balances'),
          ),
          IconButton(
            key: const Key('theme_toggle_btn'),
            tooltip: themeTooltip,
            icon: Icon(themeIcon),
            onPressed: () =>
                ref.read(appThemeModeProvider.notifier).cycleThemeMode(),
          ),
          IconButton(
            key: const Key('open_notifications_btn'),
            tooltip: 'Notifications & Reminders',
            icon: Badge.count(
              count: notifications.length,
              isLabelVisible: notifications.isNotEmpty,
              child: const Icon(Icons.notifications_outlined),
            ),
            onPressed: () =>
                NotificationsSheet.show(context, notifications: notifications),
          ),
          IconButton(
            key: const Key('join_trip_code_btn'),
            icon: const Icon(Icons.group_add_outlined),
            tooltip: 'Join trip with invite code',
            onPressed: () => _handleJoinTrip(context, ref),
          ),
        ],
      ),
      floatingActionButton: FloatingActionButton.extended(
        key: const Key('plan_trip_fab'),
        onPressed: () => _handlePlanTrip(context),
        icon: const Icon(Icons.add),
        label: const Text('Plan trip'),
      ),
      body: tripsAsync.when(
        loading: () => const Center(child: CircularProgressIndicator()),
        error: (err, _) => Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text('Error loading trips: $err'),
          ),
        ),
        data: (trips) {
          if (trips.isEmpty) {
            return TweenAnimationBuilder<double>(
              duration: const Duration(milliseconds: 400),
              curve: Curves.easeOutCubic,
              tween: Tween<double>(begin: 0.0, end: 1.0),
              builder: (context, value, child) {
                return Opacity(
                  opacity: value,
                  child: Transform.translate(
                    offset: Offset(0, 16 * (1.0 - value)),
                    child: child,
                  ),
                );
              },
              child: Center(
                child: ResponsiveCenter(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(32),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Image.asset(
                          'assets/images/logo_transparent.png',
                          height: 80,
                          width: 80,
                          errorBuilder: (_, _, _) => Icon(
                            Icons.flight_takeoff_rounded,
                            size: 64,
                            color: theme.colorScheme.primary.withValues(
                              alpha: 0.5,
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                        Text(
                          'No trips planned yet',
                          style: theme.textTheme.titleLarge?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Plan your group budget and split expenses offline with ease.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.grey.shade600),
                        ),
                        const SizedBox(height: 24),
                        FilledButton.icon(
                          key: const Key('plan_first_trip_btn'),
                          onPressed: () => _handlePlanTrip(context),
                          icon: const Icon(Icons.add),
                          label: const Text('Plan your first trip'),
                        ),
                        if (kDebugMode) ...[
                          const SizedBox(height: 12),
                          OutlinedButton.icon(
                            key: const Key('seed_demo_trip_btn'),
                            onPressed: () async {
                              final scaffoldMessenger = ScaffoldMessenger.of(
                                context,
                              );
                              scaffoldMessenger.showSnackBar(
                                const SnackBar(
                                  content: Text('Setting up demo trip...'),
                                  duration: Duration(seconds: 1),
                                ),
                              );
                              try {
                                final tripId =
                                    await DemoDataSeeder.seedDemoTrip(
                                      tripRepo: ref.read(
                                        tripRepositoryProvider,
                                      ),
                                      expenseRepo: ref.read(
                                        expenseRepositoryProvider,
                                      ),
                                      itineraryRepo: ref.read(
                                        itineraryRepositoryProvider,
                                      ),
                                      placeRepo: ref.read(
                                        tripPlaceRepositoryProvider,
                                      ),
                                    );
                                if (context.mounted) {
                                  context.go('/trips/$tripId');
                                }
                              } catch (e) {
                                scaffoldMessenger.showSnackBar(
                                  SnackBar(
                                    content: Text(
                                      'Failed to seed demo trip: $e',
                                    ),
                                  ),
                                );
                              }
                            },
                            icon: const Icon(Icons.auto_awesome),
                            label: const Text('Explore with demo trip'),
                          ),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            );
          }

          final filteredTrips = _applyFilters(trips);

          return TweenAnimationBuilder<double>(
            duration: const Duration(milliseconds: 400),
            curve: Curves.easeOutCubic,
            tween: Tween<double>(begin: 0.0, end: 1.0),
            builder: (context, value, child) {
              return Opacity(
                opacity: value,
                child: Transform.translate(
                  offset: Offset(0, 16 * (1.0 - value)),
                  child: child,
                ),
              );
            },
            child: ResponsiveCenter(
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 6, 16, 4),
                    child: TextField(
                      key: const Key('trip_search_field'),
                      controller: _searchController,
                      style: theme.textTheme.bodyMedium,
                      onChanged: (v) => setState(() => _searchQuery = v),
                      decoration: InputDecoration(
                        hintText: 'Search trips, destinations, or travelers',
                        prefixIcon: const Icon(Icons.search, size: 19),
                        isDense: true,
                        contentPadding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 9,
                        ),
                        suffixIcon: _searchQuery.isNotEmpty
                            ? IconButton(
                                icon: const Icon(Icons.clear, size: 18),
                                onPressed: () {
                                  _searchController.clear();
                                  setState(() => _searchQuery = '');
                                },
                              )
                            : null,
                      ),
                    ),
                  ),
                  SingleChildScrollView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(
                      children: [
                        for (final entry in const [
                          ('all', 'All'),
                          ('upcoming', 'Upcoming'),
                          ('active', 'Active'),
                          ('completed', 'Completed'),
                        ]) ...[
                          ChoiceChip(
                            key: Key('trip_filter_${entry.$1}'),
                            visualDensity: VisualDensity.compact,
                            label: Text(entry.$2),
                            selected: _statusFilter == entry.$1,
                            onSelected: (_) =>
                                setState(() => _statusFilter = entry.$1),
                          ),
                          const SizedBox(width: 6),
                        ],
                      ],
                    ),
                  ),
                  Expanded(
                    child: filteredTrips.isEmpty
                        ? Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(
                                  Icons.search_off_rounded,
                                  size: 44,
                                  color: Colors.grey.shade400,
                                ),
                                const SizedBox(height: 8),
                                Text(
                                  'No trips match your filter',
                                  style: theme.textTheme.titleMedium,
                                ),
                                const SizedBox(height: 8),
                                TextButton(
                                  onPressed: () {
                                    _searchController.clear();
                                    setState(() {
                                      _searchQuery = '';
                                      _statusFilter = 'all';
                                    });
                                  },
                                  child: const Text('Clear filters'),
                                ),
                              ],
                            ),
                          )
                        : ListView.separated(
                            padding: const EdgeInsets.fromLTRB(16, 10, 16, 88),
                            itemCount: filteredTrips.length,
                            separatorBuilder: (context, index) =>
                                const SizedBox(height: 12),
                            itemBuilder: staggered((context, index) {
                              final trip = filteredTrips[index];
                              final isOverBudget =
                                  trip.remainingBudgetPaise < 0;
                              final double budgetProgress =
                                  trip.totalBudgetPaise > 0
                                  ? (trip.totalSpentPaise /
                                            trip.totalBudgetPaise)
                                        .clamp(0.0, 1.0)
                                  : 0.0;
                              final isCritical =
                                  trip.totalBudgetPaise > 0 &&
                                  (trip.totalSpentPaise /
                                          trip.totalBudgetPaise) >=
                                      0.90;
                              final isWarning =
                                  trip.totalBudgetPaise > 0 &&
                                  (trip.totalSpentPaise /
                                          trip.totalBudgetPaise) >=
                                      0.70 &&
                                  !isCritical;

                              final burnColor = isOverBudget || isCritical
                                  ? theme.colorScheme.error
                                  : isWarning
                                  ? Colors.amber.shade700
                                  : const Color(0xFF10B981); // Emerald Green
                              final hasCover =
                                  trip.coverPhotoPath != null &&
                                  trip.coverPhotoPath!.isNotEmpty &&
                                  File(trip.coverPhotoPath!).existsSync();
                              final dateSpan = formatTripDateSpan(
                                trip.startDate,
                                trip.endDate,
                              );

                              return PressScale(
                                child: Card(
                                  clipBehavior: Clip.antiAlias,
                                  child: InkWell(
                                    onTap: () =>
                                        context.go('/trips/${trip.id}'),
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        if (hasCover)
                                          SizedBox(
                                            key: Key(
                                              'trip_cover_banner_${trip.id}',
                                            ),
                                            height: 118,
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
                                                      begin:
                                                          Alignment.topCenter,
                                                      end: Alignment
                                                          .bottomCenter,
                                                      colors: [
                                                        Colors.black.withValues(
                                                          alpha: 0.1,
                                                        ),
                                                        Colors.black.withValues(
                                                          alpha: 0.6,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                                Positioned(
                                                  left: 12,
                                                  bottom: 10,
                                                  right: 12,
                                                  child: Wrap(
                                                    spacing: 6,
                                                    runSpacing: 4,
                                                    children: [
                                                      if (trip.destination !=
                                                              null &&
                                                          trip.destination!
                                                              .trim()
                                                              .isNotEmpty)
                                                        _CoverOverlayChip(
                                                          icon:
                                                              Icons.location_on,
                                                          label: trip
                                                              .destination!
                                                              .trim(),
                                                        ),
                                                      if (dateSpan != null)
                                                        _CoverOverlayChip(
                                                          icon:
                                                              Icons.date_range,
                                                          label: dateSpan,
                                                        ),
                                                      if (trip.isLocked)
                                                        const _CoverOverlayChip(
                                                          icon: Icons
                                                              .lock_rounded,
                                                          label: 'Locked',
                                                        )
                                                      else if (trip.isCompleted)
                                                        const _CoverOverlayChip(
                                                          icon: Icons
                                                              .check_circle,
                                                          label: 'Completed',
                                                        ),
                                                    ],
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        Padding(
                                          padding: const EdgeInsets.all(14),
                                          child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              Row(
                                                crossAxisAlignment:
                                                    CrossAxisAlignment.start,
                                                children: [
                                                  Expanded(
                                                    child: Column(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Row(
                                                          children: [
                                                            Expanded(
                                                              child: Text(
                                                                trip.name,
                                                                maxLines: 1,
                                                                overflow:
                                                                    TextOverflow
                                                                        .ellipsis,
                                                                style: theme
                                                                    .textTheme
                                                                    .titleMedium
                                                                    ?.copyWith(
                                                                      fontWeight:
                                                                          FontWeight
                                                                              .bold,
                                                                    ),
                                                              ),
                                                            ),
                                                            if (trip.isCompleted &&
                                                                !hasCover) ...[
                                                              const SizedBox(
                                                                width: 8,
                                                              ),
                                                              Container(
                                                                padding:
                                                                    const EdgeInsets.symmetric(
                                                                      horizontal:
                                                                          8,
                                                                      vertical:
                                                                          2,
                                                                    ),
                                                                decoration: BoxDecoration(
                                                                  color:
                                                                      const Color(
                                                                        0xFF10B981,
                                                                      ).withValues(
                                                                        alpha:
                                                                            0.14,
                                                                      ),
                                                                  borderRadius:
                                                                      BorderRadius.circular(
                                                                        10,
                                                                      ),
                                                                ),
                                                                child: const Text(
                                                                  'Completed',
                                                                  style: TextStyle(
                                                                    fontSize:
                                                                        10,
                                                                    fontWeight:
                                                                        FontWeight
                                                                            .bold,
                                                                    color: Color(
                                                                      0xFF059669,
                                                                    ),
                                                                  ),
                                                                ),
                                                              ),
                                                            ],
                                                          ],
                                                        ),
                                                        const SizedBox(
                                                          height: 4,
                                                        ),
                                                        Text(
                                                          '${trip.days} ${trip.days == 1 ? "day" : "days"} • ${trip.travelers.length} ${trip.travelers.length == 1 ? "traveler" : "travelers"}${!hasCover && dateSpan != null ? " • $dateSpan" : ""}',
                                                          maxLines: 1,
                                                          overflow: TextOverflow
                                                              .ellipsis,
                                                          style: TextStyle(
                                                            fontSize: 12,
                                                            color: Colors
                                                                .grey
                                                                .shade600,
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  PopupMenuButton<String>(
                                                    key: Key(
                                                      'trip_menu_${trip.id}',
                                                    ),
                                                    tooltip: 'Trip options',
                                                    onSelected: (action) async {
                                                      if (action == 'clone') {
                                                        await TripCloneDialog.show(
                                                          context,
                                                          ref,
                                                          trip,
                                                        );
                                                      } else if (action ==
                                                          'status') {
                                                        final next =
                                                            trip.isCompleted
                                                            ? 'active'
                                                            : 'completed';
                                                        await ref
                                                            .read(
                                                              tripRepositoryProvider,
                                                            )
                                                            .updateTripDetails(
                                                              tripId: trip.id,
                                                              name: trip.name,
                                                              totalBudgetPaise:
                                                                  trip.totalBudgetPaise,
                                                              days: trip.days,
                                                              status: next,
                                                            );
                                                      } else if (action ==
                                                          'delete') {
                                                        await _confirmDelete(
                                                          context,
                                                          ref,
                                                          trip,
                                                        );
                                                      }
                                                    },
                                                    itemBuilder: (_) => [
                                                      const PopupMenuItem(
                                                        value: 'clone',
                                                        child: ListTile(
                                                          leading: Icon(
                                                            Icons
                                                                .copy_all_outlined,
                                                          ),
                                                          title: Text(
                                                            'Duplicate as template',
                                                          ),
                                                          dense: true,
                                                        ),
                                                      ),
                                                      PopupMenuItem(
                                                        value: 'status',
                                                        child: ListTile(
                                                          leading: Icon(
                                                            trip.isCompleted
                                                                ? Icons
                                                                      .replay_rounded
                                                                : Icons
                                                                      .check_circle_outline,
                                                          ),
                                                          title: Text(
                                                            trip.isCompleted
                                                                ? 'Mark active'
                                                                : 'Mark completed',
                                                          ),
                                                          dense: true,
                                                        ),
                                                      ),
                                                      const PopupMenuItem(
                                                        value: 'delete',
                                                        child: ListTile(
                                                          leading: Icon(
                                                            Icons
                                                                .delete_outline,
                                                          ),
                                                          title: Text(
                                                            'Delete trip',
                                                          ),
                                                          dense: true,
                                                        ),
                                                      ),
                                                    ],
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 12),
                                              Row(
                                                children: [
                                                  Expanded(
                                                    child: Column(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .start,
                                                      children: [
                                                        Text(
                                                          'Budget',
                                                          style: TextStyle(
                                                            fontSize: 12,
                                                            color: Colors
                                                                .grey
                                                                .shade600,
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                          height: 2,
                                                        ),
                                                        FittedBox(
                                                          fit: BoxFit.scaleDown,
                                                          alignment: Alignment
                                                              .centerLeft,
                                                          child: Text(
                                                            Money.formatAmount(
                                                              trip.totalBudgetPaise,
                                                              currencyCode:
                                                                  trip.currency,
                                                            ),
                                                            style:
                                                                const TextStyle(
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .bold,
                                                                ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  Expanded(
                                                    child: Column(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .center,
                                                      children: [
                                                        Text(
                                                          'Spent',
                                                          style: TextStyle(
                                                            fontSize: 12,
                                                            color: Colors
                                                                .grey
                                                                .shade600,
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                          height: 2,
                                                        ),
                                                        FittedBox(
                                                          fit: BoxFit.scaleDown,
                                                          alignment:
                                                              Alignment.center,
                                                          child: Text(
                                                            Money.formatAmount(
                                                              trip.totalSpentPaise,
                                                              currencyCode:
                                                                  trip.currency,
                                                            ),
                                                            style:
                                                                const TextStyle(
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .bold,
                                                                ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                  Expanded(
                                                    child: Column(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      crossAxisAlignment:
                                                          CrossAxisAlignment
                                                              .end,
                                                      children: [
                                                        Text(
                                                          isOverBudget
                                                              ? 'Over by'
                                                              : 'Remaining',
                                                          style: TextStyle(
                                                            fontSize: 12,
                                                            color: isOverBudget
                                                                ? theme
                                                                      .colorScheme
                                                                      .error
                                                                : Colors
                                                                      .grey
                                                                      .shade600,
                                                          ),
                                                        ),
                                                        const SizedBox(
                                                          height: 2,
                                                        ),
                                                        FittedBox(
                                                          fit: BoxFit.scaleDown,
                                                          alignment: Alignment
                                                              .centerRight,
                                                          child: Text(
                                                            Money.formatAmount(
                                                              trip.remainingBudgetPaise
                                                                  .abs(),
                                                              currencyCode:
                                                                  trip.currency,
                                                            ),
                                                            style: TextStyle(
                                                              fontWeight:
                                                                  FontWeight
                                                                      .bold,
                                                              color:
                                                                  isOverBudget
                                                                  ? theme
                                                                        .colorScheme
                                                                        .error
                                                                  : theme
                                                                        .colorScheme
                                                                        .primary,
                                                            ),
                                                          ),
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ],
                                              ),
                                              const SizedBox(height: 12),
                                              // Visual Budget Burn Bar
                                              AnimatedProgressBar(
                                                value: budgetProgress,
                                                color: burnColor,
                                                backgroundColor: theme
                                                    .colorScheme
                                                    .surfaceContainerHighest
                                                    .withValues(alpha: 0.5),
                                                height: 8,
                                              ),
                                              if (trip
                                                  .travelers
                                                  .isNotEmpty) ...[
                                                const SizedBox(height: 12),
                                                Row(
                                                  children: [
                                                    SizedBox(
                                                      height: 26,
                                                      child: Row(
                                                        mainAxisSize:
                                                            MainAxisSize.min,
                                                        children: [
                                                          for (
                                                            int i = 0;
                                                            i <
                                                                trip.travelers
                                                                    .take(4)
                                                                    .length;
                                                            i++
                                                          )
                                                            Align(
                                                              widthFactor: 0.75,
                                                              child: TravelerAvatar(
                                                                name: trip
                                                                    .travelers[i]
                                                                    .name,
                                                                avatarPath: trip
                                                                    .travelers[i]
                                                                    .avatarPath,
                                                                radius: 12,
                                                                fontSize: 9,
                                                              ),
                                                            ),
                                                          if (trip
                                                                  .travelers
                                                                  .length >
                                                              4)
                                                            Padding(
                                                              padding:
                                                                  const EdgeInsets.only(
                                                                    left: 6,
                                                                  ),
                                                              child: Text(
                                                                '+${trip.travelers.length - 4}',
                                                                style: TextStyle(
                                                                  fontSize: 11,
                                                                  fontWeight:
                                                                      FontWeight
                                                                          .bold,
                                                                  color: theme
                                                                      .colorScheme
                                                                      .onSurfaceVariant,
                                                                ),
                                                              ),
                                                            ),
                                                        ],
                                                      ),
                                                    ),
                                                    if (!hasCover &&
                                                        trip.destination !=
                                                            null &&
                                                        trip.destination!
                                                            .trim()
                                                            .isNotEmpty) ...[
                                                      const Spacer(),
                                                      Container(
                                                        padding:
                                                            const EdgeInsets.symmetric(
                                                              horizontal: 8,
                                                              vertical: 3,
                                                            ),
                                                        decoration: BoxDecoration(
                                                          color: theme
                                                              .colorScheme
                                                              .primaryContainer
                                                              .withValues(
                                                                alpha: 0.6,
                                                              ),
                                                          borderRadius:
                                                              BorderRadius.circular(
                                                                12,
                                                              ),
                                                        ),
                                                        child: Row(
                                                          mainAxisSize:
                                                              MainAxisSize.min,
                                                          children: [
                                                            Icon(
                                                              Icons.location_on,
                                                              size: 12,
                                                              color: theme
                                                                  .colorScheme
                                                                  .primary,
                                                            ),
                                                            const SizedBox(
                                                              width: 4,
                                                            ),
                                                            Text(
                                                              trip.destination!
                                                                  .trim(),
                                                              style: TextStyle(
                                                                fontSize: 11,
                                                                fontWeight:
                                                                    FontWeight
                                                                        .w600,
                                                                color: theme
                                                                    .colorScheme
                                                                    .onPrimaryContainer,
                                                              ),
                                                            ),
                                                          ],
                                                        ),
                                                      ),
                                                    ],
                                                  ],
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                              );
                            }),
                          ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class _CoverOverlayChip extends StatelessWidget {
  final IconData icon;
  final String label;

  const _CoverOverlayChip({required this.icon, required this.label});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 12, color: Colors.white),
          const SizedBox(width: 4),
          Text(
            label,
            style: const TextStyle(
              fontSize: 11,
              fontWeight: FontWeight.w600,
              color: Colors.white,
            ),
          ),
        ],
      ),
    );
  }
}
