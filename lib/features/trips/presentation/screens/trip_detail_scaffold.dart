import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../../../core/services/home_widget_service.dart';
import '../../../../core/widgets/motion.dart';
import '../../../../core/sync/sync_models.dart';
import '../../../../core/sync/sync_providers.dart';
import '../../../../data/providers.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../trips/domain/trip_model.dart';
import '../../../budget/presentation/screens/budget_sliders_screen.dart';
import '../../../dashboard/presentation/screens/dashboard_screen.dart';
import '../../../expenses/presentation/screens/expense_list_screen.dart';
import '../../../settle/presentation/screens/settle_screen.dart';
import '../../../settings/presentation/screens/settings_screen.dart';

/// Main tab scaffold for a selected trip, maintaining live auto-sync when connected.
class TripDetailScaffold extends ConsumerStatefulWidget {
  final String tripId;

  const TripDetailScaffold({
    super.key,
    required this.tripId,
  });

  @override
  ConsumerState<TripDetailScaffold> createState() => _TripDetailScaffoldState();
}

class _TripDetailScaffoldState extends ConsumerState<TripDetailScaffold>
    with WidgetsBindingObserver, SingleTickerProviderStateMixin {
  int _currentIndex = 0;
  late final AnimationController _tabAnim = AnimationController(
    vsync: this,
    duration: Motion.medium,
    value: 1,
  );
  Timer? _liveSyncTimer;
  String? _activeTransportSignature;
  bool _hostWifiRestored = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _liveSyncTimer?.cancel();
    _tabAnim.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      final engine = ref.read(syncEngineProvider);
      if (engine.hasLiveTransport(widget.tripId)) {
        engine.scheduleAutoSync(widget.tripId);
      }
    }
  }

  void _reconcileLiveSync(TripSyncRoom? room, bool hasCloudBackend) {
    if (Platform.environment.containsKey('FLUTTER_TEST')) return;

    if (room == null) {
      _liveSyncTimer?.cancel();
      _liveSyncTimer = null;
      _activeTransportSignature = null;
      return;
    }

    final engine = ref.read(syncEngineProvider);
    final wifiServer = ref.read(localShareServerProvider);

    if (room.wifiServerEnabled &&
        !_hostWifiRestored &&
        (!wifiServer.isRunning || wifiServer.activeTripId != widget.tripId)) {
      _hostWifiRestored = true;
      unawaited(
        engine
            .buildTripSnapshot(widget.tripId, inviteCode: room.inviteCode)
            .then(
              (snap) => wifiServer.start(
                snap,
                onSnapshotRequested: (tId) => engine.buildTripSnapshot(
                  tId,
                  inviteCode: room.inviteCode,
                ),
                onPushItems: engine.receiveLanPush,
              ),
              onError: (_) => null,
            ),
      );
    }

    final hasLive = hasCloudBackend || room.hasLanPeer;
    if (!hasLive) {
      _liveSyncTimer?.cancel();
      _liveSyncTimer = null;
      _activeTransportSignature = null;
      return;
    }

    final sig = '${room.inviteCode}:${room.lanHost ?? ""}:$hasCloudBackend';
    if (_activeTransportSignature != sig) {
      _activeTransportSignature = sig;
      _liveSyncTimer?.cancel();
      unawaited(engine.syncTrip(widget.tripId));
      _liveSyncTimer = Timer.periodic(
        const Duration(seconds: 4),
        (_) {
          if (mounted) {
            unawaited(engine.syncTrip(widget.tripId));
          }
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final tripAsync = ref.watch(tripDetailsProvider(widget.tripId));
    ref.listen<AsyncValue<TripWithDetails?>>(
      tripDetailsProvider(widget.tripId),
      (prev, next) {
        final trip = next.asData?.value;
        if (trip != null && !Platform.environment.containsKey('FLUTTER_TEST')) {
          unawaited(
            ref
                .read(homeWidgetClientProvider)
                .updateWidget(HomeWidgetSnapshot.fromTrip(trip)),
          );
        }
      },
    );
    final room = ref.watch(tripSyncRoomProvider(widget.tripId)).value;
    final cloudConfig = ref.watch(cloudBackendConfigProvider);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _reconcileLiveSync(room, cloudConfig.isConfigured);
      }
    });

    return tripAsync.when(
      loading: () => const Scaffold(
        body: SafeArea(child: SkeletonList(count: 4, itemHeight: 110)),
      ),
      error: (err, _) => Scaffold(
        appBar: AppBar(title: const Text('Trip')),
        body: Center(child: Text('Error loading trip: $err')),
      ),
      data: (trip) {
        if (trip == null) {
          return Scaffold(
            appBar: AppBar(title: const Text('Trip not found')),
            body: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('This trip does not exist or was deleted.'),
                  const SizedBox(height: 16),
                  FilledButton(
                    onPressed: () => context.go('/'),
                    child: const Text('Go home'),
                  ),
                ],
              ),
            ),
          );
        }

        final pages = [
          DashboardScreen(trip: trip),
          ExpenseListScreen(trip: trip),
          BudgetSlidersScreen(trip: trip),
          SettleScreen(trip: trip),
          SettingsScreen(trip: trip),
        ];

        final l10n = AppLocalizations.of(context);
        final cs = Theme.of(context).colorScheme;
        final packingBadge = trip.checklistTotalCount > 0
            ? ' (${trip.checklistDoneCount}/${trip.checklistTotalCount})'
            : '';
        final bookingBadge =
            trip.bookingCount > 0 ? ' (${trip.bookingCount})' : '';

        return Scaffold(
          body: Column(
            children: [
              Expanded(
                child: FadeTransition(
                  opacity: CurvedAnimation(
                    parent: _tabAnim,
                    curve: Motion.emphasized,
                  ),
                  child: SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, 0.015),
                      end: Offset.zero,
                    ).animate(
                      CurvedAnimation(parent: _tabAnim, curve: Motion.emphasized),
                    ),
                    child: IndexedStack(
                      index: _currentIndex,
                      children: pages,
                    ),
                  ),
                ),
              ),
              Material(
                color: cs.surfaceContainerLow,
                child: Container(
                  key: const Key('trip_plan_quick_bar'),
                  height: 40,
                  decoration: BoxDecoration(
                    border: Border(
                      top: BorderSide(
                        color: cs.outlineVariant.withValues(alpha: 0.5),
                      ),
                    ),
                  ),
                  child: ListView(
                    scrollDirection: Axis.horizontal,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    children: [
                      _planShortcutChip(
                        context,
                        icon: Icons.event_note_outlined,
                        label: 'Plan Hub',
                        onTap: () => context.push('/trips/${trip.id}/plan?tab=0'),
                      ),
                      const SizedBox(width: 6),
                      _planShortcutChip(
                        context,
                        icon: Icons.confirmation_number_outlined,
                        label: 'Bookings$bookingBadge',
                        onTap: () => context.push('/trips/${trip.id}/plan?tab=1'),
                      ),
                      const SizedBox(width: 6),
                      _planShortcutChip(
                        context,
                        icon: Icons.checklist_rounded,
                        label: 'Packing$packingBadge',
                        onTap: () => context.push('/trips/${trip.id}/plan?tab=2'),
                      ),
                      const SizedBox(width: 6),
                      _planShortcutChip(
                        context,
                        icon: Icons.map_outlined,
                        label: 'Map',
                        onTap: () => context.push('/trips/${trip.id}/plan?tab=3'),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          bottomNavigationBar: NavigationBar(
            selectedIndex: _currentIndex,
            onDestinationSelected: (idx) {
              if (idx != _currentIndex && !Motion.reduced(context)) {
                _tabAnim.forward(from: 0);
              }
              setState(() => _currentIndex = idx);
              final engine = ref.read(syncEngineProvider);
              if (engine.hasLiveTransport(widget.tripId)) {
                engine.scheduleAutoSync(widget.tripId);
              }
            },
            destinations: [
              NavigationDestination(
                icon: const Icon(Icons.dashboard_outlined),
                selectedIcon: const Icon(Icons.dashboard),
                label: l10n?.dashboardTab ?? 'Dashboard',
              ),
              NavigationDestination(
                icon: const Icon(Icons.receipt_long_outlined),
                selectedIcon: const Icon(Icons.receipt_long),
                label: l10n?.expensesTab ?? 'Expenses',
              ),
              NavigationDestination(
                icon: const Icon(Icons.tune_outlined),
                selectedIcon: const Icon(Icons.tune),
                label: l10n?.budgetTab ?? 'Budget',
              ),
              NavigationDestination(
                icon: const Icon(Icons.handshake_outlined),
                selectedIcon: const Icon(Icons.handshake),
                label: l10n?.settleTab ?? 'Settle',
              ),
              NavigationDestination(
                icon: const Icon(Icons.settings_outlined),
                selectedIcon: const Icon(Icons.settings),
                label: l10n?.settingsTab ?? 'Settings',
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _planShortcutChip(
    BuildContext context, {
    required IconData icon,
    required String label,
    required VoidCallback onTap,
  }) {
    final cs = Theme.of(context).colorScheme;
    return Center(
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            color: cs.surfaceContainerHighest.withValues(alpha: 0.7),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 15, color: cs.primary),
              const SizedBox(width: 5),
              Text(
                label,
                style: Theme.of(context).textTheme.labelMedium?.copyWith(
                      fontWeight: FontWeight.w600,
                      color: cs.onSurface,
                    ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
