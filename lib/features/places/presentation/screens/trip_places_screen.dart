import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/constants/categories.dart';
import '../../../../core/widgets/responsive_center.dart';
import '../../../../data/providers.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/trip_place_model.dart';
import '../../services/place_lookup_service.dart';

/// Screen for managing trip stops & visual route map ("Places & Route") by
/// place name & area — no manual coordinates needed — featuring an interactive
/// cartographic vector map, curved Bezier route trail, pin spotlight HUD,
/// day-by-day timeline cards, OpenStreetMap search, and Google Maps directions.
class TripPlacesScreen extends ConsumerStatefulWidget {
  final String tripId;

  const TripPlacesScreen({
    super.key,
    required this.tripId,
  });

  @override
  ConsumerState<TripPlacesScreen> createState() => _TripPlacesScreenState();
}

class _TripPlacesScreenState extends ConsumerState<TripPlacesScreen> {
  String _filter = 'all'; // 'all', 'visited', 'planned'
  int? _selectedDay;
  String? _selectedPlaceId;
  bool _importingItinerary = false;

  Future<void> _openInMaps(TripPlaceModel place, TripWithDetails trip) async {
    try {
      await launchUrl(
        place.buildGoogleMapsUri(destinationHint: trip.destination),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not open Maps for ${place.name}')),
        );
      }
    }
  }

  Future<void> _openFullRoute(
    List<TripPlaceModel> places,
    TripWithDetails trip,
  ) async {
    final uri = TripPlaceModel.buildRouteUri(
      places,
      destinationHint: trip.destination,
    );
    if (uri == null) return;
    try {
      await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not launch Google Maps route')),
        );
      }
    }
  }

  Future<void> _copyCoords(TripPlaceModel place) async {
    await Clipboard.setData(ClipboardData(text: place.formattedCoordinates));
    if (mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Copied coordinates: ${place.formattedCoordinates}'),
          behavior: SnackBarBehavior.floating,
        ),
      );
    }
  }

  Future<void> _showAddPlaceDialog(TripWithDetails trip) async {
    final result = await showDialog<_NewPlaceInput>(
      context: context,
      builder: (_) => _AddPlaceDialog(
        daysCount: max(1, trip.days),
        defaultArea: trip.destination,
        initialDay: _selectedDay ?? 1,
      ),
    );
    if (result == null) return;

    final id = await ref.read(tripPlaceRepositoryProvider).addPlace(
          tripId: trip.id,
          name: result.name,
          latitude: result.latitude,
          longitude: result.longitude,
          category: result.category,
          dayNumber: result.dayNumber,
          addressNote: result.note,
          visited: result.visited,
        );
    if (mounted) {
      setState(() => _selectedPlaceId = id);
    }
  }

  Future<void> _importFromItinerary(
    TripWithDetails trip,
    List<TripPlaceModel> existingPlaces,
  ) async {
    setState(() => _importingItinerary = true);
    try {
      final items =
          await ref.read(itineraryRepositoryProvider).getItinerary(trip.id);
      final existingNames = existingPlaces
          .map((p) => p.name.trim().toLowerCase())
          .toSet();
      final placeRepo = ref.read(tripPlaceRepositoryProvider);

      int added = 0;
      for (final item in items) {
        final rawLoc = item.location?.trim();
        final placeName = (rawLoc != null && rawLoc.isNotEmpty)
            ? rawLoc
            : item.title.trim();
        if (placeName.isEmpty ||
            existingNames.contains(placeName.toLowerCase())) {
          continue;
        }
        existingNames.add(placeName.toLowerCase());

        final mappedCat = _mapTripCategoryToPin(item.category);
        await placeRepo.addPlace(
          tripId: trip.id,
          name: placeName,
          latitude: 0.0,
          longitude: 0.0,
          category: mappedCat,
          dayNumber: item.dayNumber,
          addressNote: rawLoc != null && rawLoc.isNotEmpty
              ? item.title.trim()
              : trip.destination,
          visited: item.isCompleted,
        );
        added++;
      }

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              added > 0
                  ? 'Imported $added stop(s) from your Itinerary!'
                  : 'All itinerary locations are already in Places.',
            ),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Could not import itinerary: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _importingItinerary = false);
    }
  }

  String _mapTripCategoryToPin(String category) {
    if (category == TripCategory.food.key) return PlacePinCategory.food.key;
    if (category == TripCategory.stay.key) return PlacePinCategory.stay.key;
    if (category == TripCategory.shopping.key) {
      return PlacePinCategory.market.key;
    }
    return PlacePinCategory.spot.key;
  }

  static IconData _iconForCategory(String category) {
    switch (PlacePinCategory.fromKey(category)) {
      case PlacePinCategory.food:
        return Icons.restaurant_rounded;
      case PlacePinCategory.stay:
        return Icons.hotel_rounded;
      case PlacePinCategory.viewpoint:
        return Icons.landscape_rounded;
      case PlacePinCategory.beach:
        return Icons.beach_access_rounded;
      case PlacePinCategory.market:
        return Icons.shopping_bag_rounded;
      case PlacePinCategory.spot:
        return Icons.place_rounded;
    }
  }

  static Color _colorForCategory(String category, ColorScheme scheme) {
    switch (PlacePinCategory.fromKey(category)) {
      case PlacePinCategory.food:
        return const Color(0xFFEA580C);
      case PlacePinCategory.stay:
        return const Color(0xFF7C3AED);
      case PlacePinCategory.viewpoint:
        return const Color(0xFF0D9488);
      case PlacePinCategory.beach:
        return const Color(0xFF0284C7);
      case PlacePinCategory.market:
        return const Color(0xFFDB2777);
      case PlacePinCategory.spot:
        return scheme.primary;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tripAsync = ref.watch(tripDetailsProvider(widget.tripId));
    final placesAsync = ref.watch(tripPlacesProvider(widget.tripId));
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final isDark = theme.brightness == Brightness.dark;

    return tripAsync.when(
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        appBar: AppBar(title: const Text('Places & Route')),
        body: Center(child: Text('Error: $err')),
      ),
      data: (trip) {
        if (trip == null) {
          return const Scaffold(body: Center(child: Text('Trip not found')));
        }
        final allPlaces = placesAsync.value ?? const <TripPlaceModel>[];

        final availableDays = allPlaces.map((p) => p.dayNumber).toSet().toList()
          ..sort();

        final visiblePlaces = allPlaces.where((p) {
          if (_selectedDay != null && p.dayNumber != _selectedDay) {
            return false;
          }
          if (_filter == 'visited') return p.visited;
          if (_filter == 'planned') return !p.visited;
          return true;
        }).toList();

        final mapPlaces = visiblePlaces.isNotEmpty ? visiblePlaces : allPlaces;
        final selectedPlace = mapPlaces.isNotEmpty
            ? mapPlaces.cast<TripPlaceModel?>().firstWhere(
                  (p) => p?.id == _selectedPlaceId,
                  orElse: () => mapPlaces.first,
                )
            : null;

        final visitedCount = allPlaces.where((p) => p.visited).length;

        return Scaffold(
          appBar: AppBar(
            title: Text('${trip.name} • Route Map'),
            actions: [
              IconButton(
                key: const Key('import_itinerary_places_btn'),
                tooltip: 'Sync from Itinerary',
                icon: _importingItinerary
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.playlist_add_check_rounded),
                onPressed: _importingItinerary
                    ? null
                    : () => _importFromItinerary(trip, allPlaces),
              ),
            ],
          ),
          floatingActionButton: FloatingActionButton.extended(
            key: const Key('add_place_pin_fab'),
            onPressed: () => _showAddPlaceDialog(trip),
            icon: const Icon(Icons.add_location_alt_rounded),
            label: const Text('Add stop'),
          ),
          body: ResponsiveCenter(
            child: allPlaces.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            width: 88,
                            height: 88,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                colors: [
                                  colorScheme.primaryContainer,
                                  colorScheme.tertiaryContainer,
                                ],
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                              ),
                            ),
                            child: Icon(
                              Icons.explore_rounded,
                              size: 46,
                              color: colorScheme.primary,
                            ),
                          ),
                          const SizedBox(height: 16),
                          Text(
                            'Map your trip stops',
                            style: theme.textTheme.titleLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Text(
                            'Add beaches, cafes, stays, or viewpoints just by typing their name — or pull them straight from your Itinerary.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 20),
                          FilledButton.icon(
                            onPressed: () => _showAddPlaceDialog(trip),
                            icon: const Icon(Icons.add_location_alt_rounded),
                            label: const Text('Add first stop'),
                          ),
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            onPressed: _importingItinerary
                                ? null
                                : () => _importFromItinerary(trip, allPlaces),
                            icon: const Icon(Icons.event_note_rounded),
                            label: const Text('Import from Itinerary'),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 92),
                    children: [
                      // Interactive Stylized Atlas Route Map Card
                      Card(
                        key: const Key('offline_places_map_preview'),
                        clipBehavior: Clip.antiAlias,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(20),
                          side: BorderSide(
                            color: colorScheme.outlineVariant
                                .withValues(alpha: 0.75),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SizedBox(
                              height: 230,
                              width: double.infinity,
                              child: LayoutBuilder(
                                builder: (context, constraints) {
                                  final canvasSize = Size(
                                    constraints.maxWidth,
                                    constraints.maxHeight,
                                  );
                                  final layoutPoints = _computePinLayout(
                                    canvasSize,
                                    mapPlaces,
                                  );

                                  return GestureDetector(
                                    behavior: HitTestBehavior.opaque,
                                    onTapUp: (details) {
                                      final tapped = _hitTestPin(
                                        details.localPosition,
                                        layoutPoints,
                                        mapPlaces,
                                      );
                                      if (tapped != null) {
                                        setState(
                                          () => _selectedPlaceId = tapped.id,
                                        );
                                      }
                                    },
                                    child: Stack(
                                      fit: StackFit.expand,
                                      children: [
                                        CustomPaint(
                                          painter: _OfflinePinClusterPainter(
                                            places: mapPlaces,
                                            positions: layoutPoints,
                                            selectedPlaceId: selectedPlace?.id,
                                            isDark: isDark,
                                            primaryColor: colorScheme.primary,
                                            visitedColor:
                                                const Color(0xFF059669),
                                            plannedColor:
                                                const Color(0xFFD97706),
                                            onPinTextColor: Colors.white,
                                            labelBgColor: isDark
                                                ? const Color(0xE60F172A)
                                                : const Color(0xEBFFFFFF),
                                            labelTextColor:
                                                colorScheme.onSurface,
                                          ),
                                        ),
                                        // Top HUD Overlay
                                        Positioned(
                                          top: 10,
                                          left: 12,
                                          right: 12,
                                          child: Row(
                                            children: [
                                              Flexible(
                                                child: _MapHudPill(
                                                  isDark: isDark,
                                                  icon: Icons.explore_rounded,
                                                  iconColor: colorScheme.primary,
                                                  label: _selectedDay != null
                                                      ? 'Day $_selectedDay Trail • ${mapPlaces.length} stops'
                                                      : '${trip.destination?.trim().isNotEmpty == true ? trip.destination!.trim() : "Trip Route"} • ${mapPlaces.length} stops',
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              _MapHudPill(
                                                isDark: isDark,
                                                icon:
                                                    Icons.check_circle_rounded,
                                                iconColor:
                                                    const Color(0xFF059669),
                                                label:
                                                    '$visitedCount/${allPlaces.length} visited',
                                              ),
                                            ],
                                          ),
                                        ),
                                        // Bottom Interactive Spotlight Tip + Legend
                                        Positioned(
                                          left: 12,
                                          right: 12,
                                          bottom: 10,
                                          child: Row(
                                            mainAxisAlignment:
                                                MainAxisAlignment.spaceBetween,
                                            children: [
                                              Flexible(
                                                child: FittedBox(
                                                  fit: BoxFit.scaleDown,
                                                  alignment:
                                                      Alignment.centerLeft,
                                                  child: Container(
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 10,
                                                      vertical: 5,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: (isDark
                                                              ? const Color(
                                                                  0xFF0F172A,
                                                                )
                                                              : Colors.white)
                                                          .withValues(
                                                        alpha: 0.88,
                                                      ),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                        20,
                                                      ),
                                                      border: Border.all(
                                                        color: colorScheme
                                                            .outlineVariant
                                                            .withValues(
                                                          alpha: 0.5,
                                                        ),
                                                      ),
                                                    ),
                                                    child: Row(
                                                      mainAxisSize:
                                                          MainAxisSize.min,
                                                      children: [
                                                        const _LegendDot(
                                                          color:
                                                              Color(0xFF059669),
                                                        ),
                                                        const SizedBox(
                                                          width: 4,
                                                        ),
                                                        Text(
                                                          'Visited',
                                                          style: theme.textTheme
                                                              .labelSmall,
                                                        ),
                                                        const SizedBox(
                                                          width: 10,
                                                        ),
                                                        const _LegendDot(
                                                          color:
                                                              Color(0xFFD97706),
                                                        ),
                                                        const SizedBox(
                                                          width: 4,
                                                        ),
                                                        Text(
                                                          'To Visit',
                                                          style: theme.textTheme
                                                              .labelSmall,
                                                        ),
                                                      ],
                                                    ),
                                                  ),
                                                ),
                                              ),
                                              const SizedBox(width: 8),
                                              FilledButton.tonalIcon(
                                                key: const Key(
                                                  'open_full_route_maps_btn',
                                                ),
                                                style: FilledButton.styleFrom(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 12,
                                                    vertical: 6,
                                                  ),
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  backgroundColor: isDark
                                                      ? colorScheme
                                                          .primaryContainer
                                                      : Colors.white
                                                          .withValues(
                                                          alpha: 0.94,
                                                        ),
                                                ),
                                                onPressed: () => _openFullRoute(
                                                  mapPlaces,
                                                  trip,
                                                ),
                                                icon: const Icon(
                                                  Icons.directions_rounded,
                                                  size: 16,
                                                ),
                                                label: Text(
                                                  _selectedDay != null
                                                      ? 'Day $_selectedDay Route'
                                                      : 'Route in Maps',
                                                  style: const TextStyle(
                                                    fontSize: 12,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ],
                                    ),
                                  );
                                },
                              ),
                            ),
                            if (selectedPlace != null)
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 14,
                                  vertical: 10,
                                ),
                                decoration: BoxDecoration(
                                  color: colorScheme.surfaceContainerHighest
                                      .withValues(alpha: 0.35),
                                  border: Border(
                                    top: BorderSide(
                                      color: colorScheme.outlineVariant
                                          .withValues(alpha: 0.5),
                                    ),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    Icon(
                                      Icons.my_location_rounded,
                                      size: 16,
                                      color: colorScheme.primary,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        'Stop #${mapPlaces.indexOf(selectedPlace) + 1} • Day ${selectedPlace.dayNumber} • ${PlacePinCategory.fromKey(selectedPlace.category).displayName}'
                                        '${selectedPlace.hasExactCoordinates ? " • GPS Pinned" : ""}',
                                        style: theme.textTheme.labelMedium
                                            ?.copyWith(
                                          fontWeight: FontWeight.w600,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    TextButton.icon(
                                      style: TextButton.styleFrom(
                                        visualDensity: VisualDensity.compact,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                        ),
                                      ),
                                      onPressed: () =>
                                          _openInMaps(selectedPlace, trip),
                                      icon: const Icon(
                                        Icons.near_me_rounded,
                                        size: 15,
                                      ),
                                      label: const Text('Navigate'),
                                    ),
                                  ],
                                ),
                              ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Status & Day Filter Strip
                      SingleChildScrollView(
                        scrollDirection: Axis.horizontal,
                        child: Row(
                          children: [
                            ChoiceChip(
                              label: Text('All (${allPlaces.length})'),
                              selected:
                                  _filter == 'all' && _selectedDay == null,
                              onSelected: (_) => setState(() {
                                _filter = 'all';
                                _selectedDay = null;
                              }),
                            ),
                            const SizedBox(width: 6),
                            ChoiceChip(
                              label: Text('Visited ($visitedCount)'),
                              selected: _filter == 'visited',
                              onSelected: (_) =>
                                  setState(() => _filter = 'visited'),
                            ),
                            const SizedBox(width: 6),
                            ChoiceChip(
                              label: Text(
                                'To Visit (${allPlaces.length - visitedCount})',
                              ),
                              selected: _filter == 'planned',
                              onSelected: (_) =>
                                  setState(() => _filter = 'planned'),
                            ),
                            if (availableDays.length > 1) ...[
                              const SizedBox(width: 10),
                              for (final d in availableDays) ...[
                                ChoiceChip(
                                  avatar: const Icon(
                                    Icons.calendar_today_rounded,
                                    size: 14,
                                  ),
                                  label: Text('Day $d'),
                                  selected: _selectedDay == d,
                                  onSelected: (sel) => setState(
                                    () => _selectedDay = sel ? d : null,
                                  ),
                                ),
                                const SizedBox(width: 6),
                              ],
                            ],
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Timeline Stop Cards
                      if (visiblePlaces.isEmpty)
                        Padding(
                          padding: const EdgeInsets.symmetric(vertical: 28),
                          child: Center(
                            child: Text(
                              'No stops match this filter.',
                              style: theme.textTheme.bodyMedium?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                        )
                      else
                        ...List.generate(visiblePlaces.length, (idx) {
                          final place = visiblePlaces[idx];
                          final prevPlace =
                              idx > 0 ? visiblePlaces[idx - 1] : null;
                          final hopKm = prevPlace?.distanceKmTo(place);
                          final isSelected = place.id == selectedPlace?.id;
                          final catColor =
                              _colorForCategory(place.category, colorScheme);
                          final isFirst = idx == 0;
                          final isLast = idx == visiblePlaces.length - 1;

                          return IntrinsicHeight(
                            child: Row(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                // Timeline vertical gutter
                                SizedBox(
                                  width: 34,
                                  child: Column(
                                    children: [
                                      Expanded(
                                        child: Container(
                                          width: 2.5,
                                          color: isFirst
                                              ? Colors.transparent
                                              : colorScheme.primary
                                                  .withValues(alpha: 0.3),
                                        ),
                                      ),
                                      AnimatedContainer(
                                        duration:
                                            const Duration(milliseconds: 180),
                                        width: isSelected ? 26 : 22,
                                        height: isSelected ? 26 : 22,
                                        decoration: BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: place.visited
                                              ? const Color(0xFF059669)
                                              : catColor,
                                          border: Border.all(
                                            color: isSelected
                                                ? colorScheme.primaryContainer
                                                : colorScheme.surface,
                                            width: isSelected ? 3 : 2,
                                          ),
                                          boxShadow: isSelected
                                              ? [
                                                  BoxShadow(
                                                    color: catColor.withValues(
                                                      alpha: 0.4,
                                                    ),
                                                    blurRadius: 8,
                                                  ),
                                                ]
                                              : null,
                                        ),
                                        child: Center(
                                          child: Text(
                                            '${idx + 1}',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                      ),
                                      Expanded(
                                        child: Container(
                                          width: 2.5,
                                          color: isLast
                                              ? Colors.transparent
                                              : colorScheme.primary
                                                  .withValues(alpha: 0.3),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Card(
                                    key: Key('place_pin_card_${place.id}'),
                                    margin: const EdgeInsets.only(bottom: 12),
                                    shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16),
                                      side: BorderSide(
                                        color: isSelected
                                            ? colorScheme.primary
                                            : colorScheme.outlineVariant
                                                .withValues(alpha: 0.7),
                                        width: isSelected ? 1.6 : 1.0,
                                      ),
                                    ),
                                    color: isSelected
                                        ? colorScheme.primaryContainer
                                            .withValues(alpha: 0.18)
                                        : null,
                                    child: InkWell(
                                      borderRadius: BorderRadius.circular(16),
                                      onTap: () => setState(
                                        () => _selectedPlaceId = place.id,
                                      ),
                                      child: Padding(
                                        padding: const EdgeInsets.all(13),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Row(
                                              children: [
                                                Container(
                                                  width: 36,
                                                  height: 36,
                                                  decoration: BoxDecoration(
                                                    color: catColor.withValues(
                                                      alpha: 0.14,
                                                    ),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      10,
                                                    ),
                                                  ),
                                                  child: Icon(
                                                    _iconForCategory(
                                                      place.category,
                                                    ),
                                                    size: 19,
                                                    color: catColor,
                                                  ),
                                                ),
                                                const SizedBox(width: 10),
                                                Expanded(
                                                  child: Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Text(
                                                        place.name,
                                                        style: theme.textTheme
                                                            .titleSmall
                                                            ?.copyWith(
                                                          fontWeight:
                                                              FontWeight.bold,
                                                        ),
                                                      ),
                                                      const SizedBox(height: 2),
                                                      Wrap(
                                                        spacing: 6,
                                                        runSpacing: 4,
                                                        crossAxisAlignment:
                                                            WrapCrossAlignment
                                                                .center,
                                                        children: [
                                                          _MiniTag(
                                                            label:
                                                                'Day ${place.dayNumber}',
                                                            color: colorScheme
                                                                .primary,
                                                          ),
                                                          _MiniTag(
                                                            label: PlacePinCategory
                                                                    .fromKey(
                                                              place.category,
                                                            ).displayName,
                                                            color: catColor,
                                                          ),
                                                          if (hopKm != null)
                                                            _MiniTag(
                                                              label: hopKm < 1
                                                                  ? '${(hopKm * 1000).round()} m hop'
                                                                  : '~${hopKm.toStringAsFixed(1)} km',
                                                              color: colorScheme
                                                                  .tertiary,
                                                            ),
                                                        ],
                                                      ),
                                                    ],
                                                  ),
                                                ),
                                                FilterChip(
                                                  label: Text(
                                                    place.visited
                                                        ? 'Visited'
                                                        : 'To Visit',
                                                  ),
                                                  selected: place.visited,
                                                  visualDensity:
                                                      VisualDensity.compact,
                                                  onSelected: (v) => ref
                                                      .read(
                                                        tripPlaceRepositoryProvider,
                                                      )
                                                      .toggleVisited(
                                                        place.id,
                                                        v,
                                                      ),
                                                ),
                                              ],
                                            ),
                                            if (place.addressNote != null &&
                                                place.addressNote!
                                                    .isNotEmpty) ...[
                                              const SizedBox(height: 8),
                                              Row(
                                                children: [
                                                  Icon(
                                                    Icons.place_outlined,
                                                    size: 14,
                                                    color: colorScheme
                                                        .onSurfaceVariant,
                                                  ),
                                                  const SizedBox(width: 4),
                                                  Expanded(
                                                    child: Text(
                                                      place.addressNote!,
                                                      style: theme
                                                          .textTheme.bodySmall
                                                          ?.copyWith(
                                                        color: colorScheme
                                                            .onSurfaceVariant,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ],
                                            const SizedBox(height: 10),
                                            Row(
                                              children: [
                                                FilledButton.tonalIcon(
                                                  key: Key(
                                                    'open_maps_place_${place.id}',
                                                  ),
                                                  style: FilledButton.styleFrom(
                                                    visualDensity:
                                                        VisualDensity.compact,
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 12,
                                                      vertical: 6,
                                                    ),
                                                  ),
                                                  onPressed: () =>
                                                      _openInMaps(place, trip),
                                                  icon: const Icon(
                                                    Icons.directions_rounded,
                                                    size: 16,
                                                  ),
                                                  label: const Text(
                                                    'Google Maps',
                                                  ),
                                                ),
                                                if (place
                                                    .hasExactCoordinates) ...[
                                                  const SizedBox(width: 6),
                                                  TextButton.icon(
                                                    style: TextButton.styleFrom(
                                                      visualDensity:
                                                          VisualDensity.compact,
                                                    ),
                                                    onPressed: () =>
                                                        _copyCoords(place),
                                                    icon: const Icon(
                                                      Icons.copy,
                                                      size: 15,
                                                    ),
                                                    label: const Text('Coords'),
                                                  ),
                                                ],
                                                const Spacer(),
                                                IconButton(
                                                  icon: const Icon(
                                                    Icons.delete_outline,
                                                    size: 18,
                                                  ),
                                                  tooltip: 'Delete place',
                                                  onPressed: () => ref
                                                      .read(
                                                        tripPlaceRepositoryProvider,
                                                      )
                                                      .deletePlace(place.id),
                                                ),
                                              ],
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        }),
                    ],
                  ),
          ),
        );
      },
    );
  }
}

/// Computes normalized screen positions for each stop inside the Atlas canvas.
List<Offset> _computePinLayout(Size size, List<TripPlaceModel> places) {
  if (places.isEmpty) return const [];

  const padX = 36.0;
  const padTop = 52.0;
  const padBottom = 56.0;
  final usableW = max(1.0, size.width - padX * 2);
  final usableH = max(1.0, size.height - padTop - padBottom);

  final geoPlaces = places.where((p) => p.hasExactCoordinates).toList();
  double minLat = 0;
  double maxLat = 0;
  double minLng = 0;
  double maxLng = 0;
  bool useGeo = false;

  if (geoPlaces.length >= 2) {
    minLat = geoPlaces.first.latitude;
    maxLat = geoPlaces.first.latitude;
    minLng = geoPlaces.first.longitude;
    maxLng = geoPlaces.first.longitude;
    for (final p in geoPlaces) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }
    useGeo = (maxLat - minLat).abs() >= 1e-5 || (maxLng - minLng).abs() >= 1e-5;
  }

  final offsets = <Offset>[];
  final latSpan = (maxLat - minLat).abs();
  final lngSpan = (maxLng - minLng).abs();

  for (int i = 0; i < places.length; i++) {
    final p = places[i];
    if (useGeo && p.hasExactCoordinates) {
      final nx = lngSpan < 1e-5 ? 0.5 : (p.longitude - minLng) / lngSpan;
      final ny = latSpan < 1e-5 ? 0.5 : 1.0 - ((p.latitude - minLat) / latSpan);
      offsets.add(Offset(padX + nx * usableW, padTop + ny * usableH));
    } else {
      final t = places.length == 1 ? 0.5 : i / (places.length - 1);
      final wave = sin(i * 1.55 + 0.3) * 0.30 + 0.50;
      offsets.add(
        Offset(padX + t * usableW, padTop + wave.clamp(0.14, 0.86) * usableH),
      );
    }
  }
  return offsets;
}

TripPlaceModel? _hitTestPin(
  Offset tap,
  List<Offset> points,
  List<TripPlaceModel> places,
) {
  TripPlaceModel? best;
  double bestDist = 36.0;
  for (int i = 0; i < points.length && i < places.length; i++) {
    final d = (points[i] - tap).distance;
    if (d <= bestDist) {
      bestDist = d;
      best = places[i];
    }
  }
  return best;
}

class _OfflinePinClusterPainter extends CustomPainter {
  final List<TripPlaceModel> places;
  final List<Offset> positions;
  final String? selectedPlaceId;
  final bool isDark;
  final Color primaryColor;
  final Color visitedColor;
  final Color plannedColor;
  final Color onPinTextColor;
  final Color labelBgColor;
  final Color labelTextColor;

  const _OfflinePinClusterPainter({
    required this.places,
    required this.positions,
    required this.selectedPlaceId,
    required this.isDark,
    required this.primaryColor,
    required this.visitedColor,
    required this.plannedColor,
    required this.onPinTextColor,
    required this.labelBgColor,
    required this.labelTextColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    // 1. Cartographic Atlas Gradient Background
    final bgShader = LinearGradient(
      colors: isDark
          ? const [Color(0xFF0B192C), Color(0xFF132D46)]
          : const [Color(0xFFF2F7F4), Color(0xFFE1EFEA)],
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
    ).createShader(Offset.zero & size);
    canvas.drawRect(Offset.zero & size, Paint()..shader = bgShader);

    // 2. Stylistic River / Coastline Water Ribbon
    final waterPath = Path()
      ..moveTo(-10, size.height * 0.78)
      ..cubicTo(
        size.width * 0.25,
        size.height * 0.56,
        size.width * 0.55,
        size.height * 0.98,
        size.width + 10,
        size.height * 0.62,
      )
      ..lineTo(size.width + 10, size.height + 10)
      ..lineTo(-10, size.height + 10)
      ..close();
    canvas.drawPath(
      waterPath,
      Paint()
        ..color = isDark
            ? const Color(0x2214B8A6)
            : const Color(0x66B2DFDB),
    );

    // 3. Subtle Topographic Contour Loops
    final contourPaint = Paint()
      ..color = isDark
          ? const Color(0x18FFFFFF)
          : const Color(0x260F766E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.1;
    for (int r = 1; r <= 3; r++) {
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(size.width * 0.22, size.height * 0.34),
          width: 75.0 * r,
          height: 44.0 * r,
        ),
        contourPaint,
      );
      canvas.drawOval(
        Rect.fromCenter(
          center: Offset(size.width * 0.80, size.height * 0.42),
          width: 65.0 * r,
          height: 40.0 * r,
        ),
        contourPaint,
      );
    }

    // 4. Fine Cartographic Coordinate Grid
    final gridPaint = Paint()
      ..color = isDark
          ? const Color(0x14FFFFFF)
          : const Color(0x160F766E)
      ..strokeWidth = 0.8;
    for (int i = 1; i < 6; i++) {
      final x = size.width * i / 6;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (int i = 1; i < 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    // Minimalist Compass Rose badge on upper-right edge
    _paintCompass(canvas, Offset(size.width - 28, 62));

    if (places.isEmpty || positions.isEmpty) return;

    // 5. Smooth Bezier Glowing Route Curve + Dashed Trail
    if (positions.length > 1) {
      final curvePath = Path()..moveTo(positions.first.dx, positions.first.dy);
      for (int i = 1; i < positions.length; i++) {
        final p0 = positions[i - 1];
        final p1 = positions[i];
        final mid = Offset((p0.dx + p1.dx) / 2, (p0.dy + p1.dy) / 2);
        final bend = (i.isEven ? -18.0 : 18.0);
        final ctrl = Offset(mid.dx, (mid.dy + bend).clamp(24.0, size.height - 24.0));
        curvePath.quadraticBezierTo(ctrl.dx, ctrl.dy, p1.dx, p1.dy);
      }

      // Soft outer route glow
      canvas.drawPath(
        curvePath,
        Paint()
          ..color = primaryColor.withValues(alpha: isDark ? 0.30 : 0.18)
          ..strokeWidth = 7.5
          ..strokeCap = StrokeCap.round
          ..style = PaintingStyle.stroke,
      );

      // Dashed crisp route line along PathMetrics
      final dashPaint = Paint()
        ..color = isDark ? const Color(0xFF5EEAD4) : primaryColor
        ..strokeWidth = 2.4
        ..strokeCap = StrokeCap.round
        ..style = PaintingStyle.stroke;

      for (final metric in curvePath.computeMetrics()) {
        double distance = 0.0;
        const dashLen = 7.0;
        const gapLen = 5.0;
        while (distance < metric.length) {
          final next = min(distance + dashLen, metric.length);
          canvas.drawPath(metric.extractPath(distance, next), dashPaint);
          distance = next + gapLen;
        }
      }
    }

    // 6. Teardrop Map Pins + Floating Pill Labels
    for (int i = 0; i < positions.length && i < places.length; i++) {
      final place = places[i];
      final tip = positions[i];
      final isSelected = place.id == selectedPlaceId;
      final pinColor = place.visited ? visitedColor : plannedColor;

      // Ground shadow under pin tip
      canvas.drawOval(
        Rect.fromCenter(center: tip, width: 14, height: 5),
        Paint()..color = Colors.black.withValues(alpha: 0.22),
      );

      // Selection halo ring
      if (isSelected) {
        canvas.drawCircle(
          tip.translate(0, -14),
          19,
          Paint()..color = pinColor.withValues(alpha: 0.24),
        );
        canvas.drawCircle(
          tip.translate(0, -14),
          19,
          Paint()
            ..color = pinColor.withValues(alpha: 0.65)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.6,
        );
      }

      // Teardrop marker body pointing to `tip`
      final radius = isSelected ? 13.0 : 11.0;
      final headCenter = tip.translate(0, -radius - 4);
      final pinPath = Path()
        ..moveTo(tip.dx, tip.dy)
        ..quadraticBezierTo(
          tip.dx - radius,
          headCenter.dy + 4,
          headCenter.dx - radius,
          headCenter.dy,
        )
        ..arcToPoint(
          Offset(headCenter.dx + radius, headCenter.dy),
          radius: Radius.circular(radius),
          clockwise: true,
        )
        ..quadraticBezierTo(
          tip.dx + radius,
          headCenter.dy + 4,
          tip.dx,
          tip.dy,
        )
        ..close();

      canvas.drawPath(pinPath, Paint()..color = pinColor);
      canvas.drawCircle(
        headCenter,
        radius - 1.5,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.85)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1.4,
      );

      // Pin index number inside teardrop head
      final numPainter = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: TextStyle(
            color: onPinTextColor,
            fontSize: isSelected ? 10.5 : 9.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      numPainter.paint(
        canvas,
        headCenter - Offset(numPainter.width / 2, numPainter.height / 2),
      );

      // Compact floating label painted directly on Canvas
      final shortTitle = place.name.length > 15
          ? '${place.name.substring(0, 14)}…'
          : place.name;
      final labelPainter = TextPainter(
        text: TextSpan(
          text: shortTitle,
          style: TextStyle(
            color: labelTextColor,
            fontSize: 10,
            fontWeight: isSelected ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      final pillW = labelPainter.width + 12;
      final pillH = labelPainter.height + 6;
      final placeAbove = headCenter.dy > 76;
      final rawLeft = tip.dx - pillW / 2;
      final double clampedLeft = rawLeft
          .clamp(8.0, max<double>(8.0, size.width - pillW - 8.0))
          .toDouble();
      final pillTop = placeAbove
          ? headCenter.dy - radius - pillH - 4
          : tip.dy + 4;

      final pillRect = RRect.fromRectAndRadius(
        Rect.fromLTWH(clampedLeft, pillTop, pillW, pillH),
        const Radius.circular(8),
      );
      canvas.drawRRect(
        pillRect,
        Paint()..color = labelBgColor,
      );
      canvas.drawRRect(
        pillRect,
        Paint()
          ..color = isSelected
              ? pinColor
              : (isDark
                  ? const Color(0x33FFFFFF)
                  : const Color(0x28000000))
          ..style = PaintingStyle.stroke
          ..strokeWidth = isSelected ? 1.4 : 0.8,
      );
      labelPainter.paint(canvas, Offset(clampedLeft + 6, pillTop + 3));
    }
  }

  void _paintCompass(Canvas canvas, Offset center) {
    final ringPaint = Paint()
      ..color = isDark ? const Color(0x33FFFFFF) : const Color(0x330F766E)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;
    canvas.drawCircle(center, 11, ringPaint);
    final nPainter = TextPainter(
      text: TextSpan(
        text: 'N',
        style: TextStyle(
          color: isDark ? const Color(0xFF5EEAD4) : primaryColor,
          fontSize: 9,
          fontWeight: FontWeight.w900,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    nPainter.paint(
      canvas,
      center - Offset(nPainter.width / 2, nPainter.height / 2),
    );
  }

  @override
  bool shouldRepaint(covariant _OfflinePinClusterPainter oldDelegate) {
    return oldDelegate.places != places ||
        oldDelegate.selectedPlaceId != selectedPlaceId ||
        oldDelegate.isDark != isDark;
  }
}

class _MapHudPill extends StatelessWidget {
  final bool isDark;
  final IconData icon;
  final Color iconColor;
  final String label;

  const _MapHudPill({
    required this.isDark,
    required this.icon,
    required this.iconColor,
    required this.label,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(
        color: (isDark ? const Color(0xFF0F172A) : Colors.white)
            .withValues(alpha: 0.90),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.08),
            blurRadius: 6,
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 14, color: iconColor),
          const SizedBox(width: 5),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 165),
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: Theme.of(context).textTheme.labelSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color;

  const _LegendDot({required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 8,
      height: 8,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: color,
      ),
    );
  }
}

class _MiniTag extends StatelessWidget {
  final String label;
  final Color color;

  const _MiniTag({required this.label, required this.color});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.11),
        borderRadius: BorderRadius.circular(6),
      ),
      child: Text(
        label,
        style: TextStyle(
          fontSize: 10.5,
          fontWeight: FontWeight.w700,
          color: color,
        ),
      ),
    );
  }
}

class _NewPlaceInput {
  final String name;
  final double latitude;
  final double longitude;
  final String category;
  final int dayNumber;
  final String? note;
  final bool visited;

  const _NewPlaceInput({
    required this.name,
    required this.latitude,
    required this.longitude,
    required this.category,
    required this.dayNumber,
    this.note,
    this.visited = true,
  });
}

class _AddPlaceDialog extends StatefulWidget {
  final int daysCount;
  final String? defaultArea;
  final int initialDay;

  const _AddPlaceDialog({
    required this.daysCount,
    this.defaultArea,
    this.initialDay = 1,
  });

  @override
  State<_AddPlaceDialog> createState() => _AddPlaceDialogState();
}

class _AddPlaceDialogState extends State<_AddPlaceDialog> {
  final _nameController = TextEditingController();
  final _noteController = TextEditingController();
  final _coordsController = TextEditingController();

  String _category = PlacePinCategory.spot.key;
  late int _dayNumber;
  bool _visited = true;
  bool _isSearching = false;
  List<PlaceSearchCandidate> _searchResults = const [];
  PlaceSearchCandidate? _selectedCandidate;
  String? _searchNote;
  String? _error;

  @override
  void initState() {
    super.initState();
    _dayNumber = widget.initialDay.clamp(1, max(1, widget.daysCount));
    final area = widget.defaultArea?.trim();
    if (area != null && area.isNotEmpty) {
      _noteController.text = area;
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _coordsController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  Future<void> _searchPlace() async {
    final query = _nameController.text.trim();
    if (query.isEmpty) {
      setState(() => _error = 'Enter a place name to search');
      return;
    }

    setState(() {
      _isSearching = true;
      _error = null;
      _searchNote = null;
    });

    final results = await PlaceLookupService.searchPlaces(
      query,
      nearCity: widget.defaultArea,
    );
    if (!mounted) return;

    setState(() {
      _isSearching = false;
      _searchResults = results;
      if (results.isEmpty) {
        _searchNote =
            'No online matches (or offline). You can still tap Save to add by name!';
      }
    });
  }

  void _pickCandidate(PlaceSearchCandidate c) {
    setState(() {
      _selectedCandidate = c;
      _nameController.text = c.shortName;
      _noteController.text = c.areaSummary;
      _coordsController.text =
          '${c.latitude.toStringAsFixed(5)}, ${c.longitude.toStringAsFixed(5)}';
      _searchResults = const [];
      _searchNote = null;
      _error = null;
    });
  }

  void _savePlace() {
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a place name');
      return;
    }

    double lat = 0.0;
    double lng = 0.0;

    final optionalCoords = TripPlaceModel.parseCoordinates(
      _coordsController.text,
    );
    if (optionalCoords != null) {
      lat = optionalCoords.$1;
      lng = optionalCoords.$2;
    } else if (_selectedCandidate != null) {
      lat = _selectedCandidate!.latitude;
      lng = _selectedCandidate!.longitude;
    }

    Navigator.of(context).pop(
      _NewPlaceInput(
        name: name,
        latitude: lat,
        longitude: lng,
        category: _category,
        dayNumber: _dayNumber,
        note: _noteController.text.trim().isNotEmpty
            ? _noteController.text.trim()
            : null,
        visited: _visited,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: const Text('Add trip stop'),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const Key('place_name_field'),
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                decoration: InputDecoration(
                  labelText: 'Place name *',
                  hintText: 'e.g. Baga Beach, Chapora Fort',
                  suffixIcon: IconButton(
                    key: const Key('search_place_map_btn'),
                    tooltip: 'Search location online (optional)',
                    onPressed: _isSearching ? null : _searchPlace,
                    icon: _isSearching
                        ? const SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.search),
                  ),
                ),
                onSubmitted: (_) => _searchPlace(),
              ),
              if (_searchResults.isNotEmpty) ...[
                const SizedBox(height: 8),
                Container(
                  constraints: const BoxConstraints(maxHeight: 160),
                  decoration: BoxDecoration(
                    color: theme.colorScheme.surfaceContainerHighest
                        .withValues(alpha: 0.4),
                    borderRadius: BorderRadius.circular(10),
                  ),
                  child: ListView.separated(
                    shrinkWrap: true,
                    itemCount: _searchResults.length,
                    separatorBuilder: (_, _) => const Divider(height: 1),
                    itemBuilder: (_, idx) {
                      final c = _searchResults[idx];
                      return ListTile(
                        dense: true,
                        leading:
                            const Icon(Icons.location_on_outlined, size: 18),
                        title: Text(
                          c.shortName,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                        subtitle: Text(
                          c.areaSummary,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11),
                        ),
                        onTap: () => _pickCandidate(c),
                      );
                    },
                  ),
                ),
              ],
              if (_searchNote != null) ...[
                const SizedBox(height: 6),
                Text(
                  _searchNote!,
                  style: TextStyle(
                    fontSize: 11,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
              const SizedBox(height: 10),
              TextField(
                key: const Key('place_area_field'),
                controller: _noteController,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Area / landmark / note (optional)',
                  hintText: 'e.g. North Goa • sunset spot',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 12),
              Text(
                'Stop Type',
                style: theme.textTheme.labelMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 6),
              Wrap(
                spacing: 6,
                runSpacing: 6,
                children: PlacePinCategory.values.map((c) {
                  final selected = _category == c.key;
                  return ChoiceChip(
                    avatar: Icon(
                      _TripPlacesScreenState._iconForCategory(c.key),
                      size: 15,
                    ),
                    label: Text(
                      c.displayName,
                      style: const TextStyle(fontSize: 11.5),
                    ),
                    selected: selected,
                    visualDensity: VisualDensity.compact,
                    onSelected: (_) => setState(() => _category = c.key),
                  );
                }).toList(),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _dayNumber,
                      decoration: const InputDecoration(
                        labelText: 'Trip Day',
                        isDense: true,
                      ),
                      items: List.generate(
                        widget.daysCount,
                        (i) => DropdownMenuItem(
                          value: i + 1,
                          child: Text('Day ${i + 1}'),
                        ),
                      ),
                      onChanged: (d) {
                        if (d != null) setState(() => _dayNumber = d);
                      },
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: SwitchListTile.adaptive(
                      contentPadding: EdgeInsets.zero,
                      title: const Text(
                        'Visited',
                        style: TextStyle(fontSize: 13),
                      ),
                      value: _visited,
                      onChanged: (v) => setState(() => _visited = v),
                    ),
                  ),
                ],
              ),
              ExpansionTile(
                tilePadding: EdgeInsets.zero,
                title: const Text(
                  'Optional: Paste Google Maps link / coords',
                  style: TextStyle(fontSize: 12),
                ),
                children: [
                  TextField(
                    key: const Key('place_coords_field'),
                    controller: _coordsController,
                    decoration: const InputDecoration(
                      labelText: 'Google Maps link or coordinates (optional)',
                      hintText: 'Only needed for exact distance hops',
                      isDense: true,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(
                    color: theme.colorScheme.error,
                    fontSize: 12,
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirm_add_place_pin_btn'),
          onPressed: _savePlace,
          child: const Text('Save stop'),
        ),
      ],
    );
  }
}
