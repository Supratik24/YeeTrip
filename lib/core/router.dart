import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../features/balances/presentation/friend_balances_screen.dart';
import '../features/bookings/presentation/screens/trip_bookings_screen.dart';
import '../features/checklists/presentation/screens/trip_checklist_screen.dart';
import '../features/expenses/presentation/screens/add_edit_expense_screen.dart';
import '../features/gallery/presentation/screens/trip_gallery_screen.dart';
import '../features/itinerary/presentation/screens/itinerary_screen.dart';
import '../features/places/presentation/screens/trip_places_screen.dart';
import '../features/splash/presentation/animated_splash_screen.dart';
import '../features/sync/presentation/widgets/join_trip_dialog.dart';
import '../features/trips/presentation/screens/trip_detail_scaffold.dart';
import '../features/trips/presentation/screens/trip_edit_screen.dart';
import '../features/trips/presentation/screens/trip_list_screen.dart';
import '../features/trips/presentation/screens/trip_plan_hub_screen.dart';
import '../features/trips/presentation/screens/trip_setup_screen.dart';

/// App router configuration with go_router.
final appRouter = GoRouter(
  initialLocation: '/splash',
  redirect: (context, state) {
    final uri = state.uri;
    if (uri.scheme == 'yeetrip' &&
        (uri.host == 'join' || uri.path == '/join')) {
      return Uri(
        path: '/join',
        queryParameters: uri.queryParameters,
      ).toString();
    }
    return null;
  },
  routes: [
    GoRoute(
      path: '/splash',
      builder: (context, state) => const AnimatedSplashScreen(),
    ),
    GoRoute(
      path: '/join',
      builder: (context, state) {
        final extraPayload = state.extra as String?;
        final inviteUri = extraPayload ??
            Uri(
              scheme: 'yeetrip',
              host: 'join',
              queryParameters: state.uri.queryParameters,
            ).toString();
        return _JoinTripDeepLinkPage(initialInviteUri: inviteUri);
      },
    ),
    GoRoute(
      path: '/',
      pageBuilder: (context, state) => CustomTransitionPage(
        key: state.pageKey,
        child: const TripListScreen(),
        transitionsBuilder: (context, animation, secondaryAnimation, child) {
          return FadeTransition(
            opacity: CurvedAnimation(
              parent: animation,
              curve: Curves.easeOut,
            ),
            child: ScaleTransition(
              scale: Tween<double>(begin: 0.98, end: 1.0).animate(
                CurvedAnimation(
                  parent: animation,
                  curve: Curves.easeOutCubic,
                ),
              ),
              child: child,
            ),
          );
        },
        transitionDuration: const Duration(milliseconds: 350),
      ),
      routes: [
        GoRoute(
          path: 'balances',
          builder: (context, state) => const FriendBalancesScreen(),
        ),
        GoRoute(
          path: 'trips/new',
          builder: (context, state) => const TripSetupScreen(),
        ),
        GoRoute(
          path: 'trips/:id',
          builder: (context, state) {
            final tripId = state.pathParameters['id']!;
            return TripDetailScaffold(tripId: tripId);
          },
          routes: [
            GoRoute(
              path: 'edit',
              builder: (context, state) {
                final tripId = state.pathParameters['id']!;
                return TripEditScreen(tripId: tripId);
              },
            ),
            GoRoute(
              path: 'itinerary',
              builder: (context, state) {
                final tripId = state.pathParameters['id']!;
                return ItineraryScreen(tripId: tripId);
              },
            ),
            GoRoute(
              path: 'gallery',
              builder: (context, state) {
                final tripId = state.pathParameters['id']!;
                return TripGalleryScreen(tripId: tripId);
              },
            ),
            GoRoute(
              path: 'places',
              builder: (context, state) {
                final tripId = state.pathParameters['id']!;
                return TripPlacesScreen(tripId: tripId);
              },
            ),
            GoRoute(
              path: 'checklists',
              builder: (context, state) {
                final tripId = state.pathParameters['id']!;
                return TripChecklistScreen(tripId: tripId);
              },
            ),
            GoRoute(
              path: 'bookings',
              builder: (context, state) {
                final tripId = state.pathParameters['id']!;
                return TripBookingsScreen(tripId: tripId);
              },
            ),
            GoRoute(
              path: 'plan',
              builder: (context, state) {
                final tripId = state.pathParameters['id']!;
                final tab =
                    int.tryParse(state.uri.queryParameters['tab'] ?? '0') ?? 0;
                return TripPlanHubScreen(
                  tripId: tripId,
                  initialTabIndex: tab,
                );
              },
            ),
            GoRoute(
              path: 'expenses/new',
              builder: (context, state) {
                final tripId = state.pathParameters['id']!;
                final qp = state.uri.queryParameters;
                return AddEditExpenseScreen(
                  tripId: tripId,
                  initialDescription: qp['desc'],
                  initialCategory: qp['cat'],
                  initialAmountDecimal: qp['amt'],
                  initialNotes: qp['notes'],
                  initialPayerId: qp['payer'],
                  initialParticipantIds: qp['with']
                      ?.split(',')
                      .where((id) => id.isNotEmpty)
                      .toSet(),
                  initialIsPersonal: qp['personal'] == '1',
                );
              },
            ),
            GoRoute(
              path: 'expenses/:expenseId/edit',
              builder: (context, state) {
                final tripId = state.pathParameters['id']!;
                final expenseId = state.pathParameters['expenseId']!;
                return AddEditExpenseScreen(
                  tripId: tripId,
                  expenseId: expenseId,
                );
              },
            ),
          ],
        ),
      ],
    ),
  ],
  errorBuilder: (context, state) => Scaffold(
    appBar: AppBar(title: const Text('Page not found')),
    body: Center(
      child: Text('No route found for ${state.uri}'),
    ),
  ),
);

/// Renders [TripListScreen] and opens [JoinTripDialog] pre-filled from a
/// `yeetrip://join?code=...&p=...` deep link.
class _JoinTripDeepLinkPage extends StatefulWidget {
  final String initialInviteUri;

  const _JoinTripDeepLinkPage({required this.initialInviteUri});

  @override
  State<_JoinTripDeepLinkPage> createState() => _JoinTripDeepLinkPageState();
}

class _JoinTripDeepLinkPageState extends State<_JoinTripDeepLinkPage> {
  String? _handledUri;

  @override
  void initState() {
    super.initState();
    _scheduleDialog();
  }

  @override
  void didUpdateWidget(covariant _JoinTripDeepLinkPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialInviteUri != widget.initialInviteUri) {
      _scheduleDialog();
    }
  }

  void _scheduleDialog() {
    if (_handledUri == widget.initialInviteUri) return;
    _handledUri = widget.initialInviteUri;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      showDialog<void>(
        context: context,
        builder: (_) => JoinTripDialog(
          initialInviteInput: widget.initialInviteUri,
        ),
      );
    });
  }

  @override
  Widget build(BuildContext context) => const TripListScreen();
}
