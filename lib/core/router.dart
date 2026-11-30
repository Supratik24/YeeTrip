import 'package:flutter/material.dart';
import 'package:go_router/go_router.dart';

import '../features/expenses/presentation/screens/add_edit_expense_screen.dart';
import '../features/gallery/presentation/screens/trip_gallery_screen.dart';
import '../features/itinerary/presentation/screens/itinerary_screen.dart';
import '../features/places/presentation/screens/trip_places_screen.dart';
import '../features/splash/presentation/animated_splash_screen.dart';
import '../features/trips/presentation/screens/trip_detail_scaffold.dart';
import '../features/trips/presentation/screens/trip_edit_screen.dart';
import '../features/trips/presentation/screens/trip_list_screen.dart';
import '../features/trips/presentation/screens/trip_setup_screen.dart';

/// App router configuration with go_router.
final appRouter = GoRouter(
  initialLocation: '/splash',
  routes: [
    GoRoute(
      path: '/splash',
      builder: (context, state) => const AnimatedSplashScreen(),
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
