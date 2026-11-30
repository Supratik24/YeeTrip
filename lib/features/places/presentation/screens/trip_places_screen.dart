import 'dart:math';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../../core/widgets/responsive_center.dart';
import '../../../../data/providers.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/trip_place_model.dart';

/// Screen for managing offline saved trip places ("Places we visited") with coordinates,
/// an offline relative pin cluster preview, and 1-tap Google Maps navigation.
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
  Future<void> _openInMaps(TripPlaceModel place) async {
    try {
      await launchUrl(
        place.googleMapsUri,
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
      builder: (_) => _AddPlaceDialog(daysCount: max(1, trip.days)),
    );
    if (result == null) return;

    await ref.read(tripPlaceRepositoryProvider).addPlace(
          tripId: trip.id,
          name: result.name,
          latitude: result.latitude,
          longitude: result.longitude,
          category: result.category,
          dayNumber: result.dayNumber,
          addressNote: result.note,
          visited: result.visited,
        );
  }

  IconData _iconForCategory(String category) {
    switch (PlacePinCategory.fromKey(category)) {
      case PlacePinCategory.food:
        return Icons.restaurant_outlined;
      case PlacePinCategory.stay:
        return Icons.hotel_outlined;
      case PlacePinCategory.viewpoint:
        return Icons.landscape_outlined;
      case PlacePinCategory.beach:
        return Icons.beach_access_outlined;
      case PlacePinCategory.market:
        return Icons.shopping_bag_outlined;
      case PlacePinCategory.spot:
        return Icons.place_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final tripAsync = ref.watch(tripDetailsProvider(widget.tripId));
    final placesAsync = ref.watch(tripPlacesProvider(widget.tripId));
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;

    return tripAsync.when(
      loading: () => const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      ),
      error: (err, _) => Scaffold(
        appBar: AppBar(title: const Text('Places & Pins')),
        body: Center(child: Text('Error: $err')),
      ),
      data: (trip) {
        if (trip == null) {
          return const Scaffold(body: Center(child: Text('Trip not found')));
        }
        final places = placesAsync.value ?? const <TripPlaceModel>[];

        return Scaffold(
          appBar: AppBar(
            title: Text('${trip.name} • Places'),
          ),
          floatingActionButton: FloatingActionButton.extended(
            key: const Key('add_place_pin_fab'),
            onPressed: () => _showAddPlaceDialog(trip),
            icon: const Icon(Icons.add_location_alt_outlined),
            label: const Text('Pin place'),
          ),
          body: ResponsiveCenter(
            child: places.isEmpty
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(28),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.location_on_outlined,
                            size: 64,
                            color: colorScheme.primary.withValues(alpha: 0.45),
                          ),
                          const SizedBox(height: 12),
                          Text(
                            'No places pinned yet',
                            style: theme.textTheme.titleMedium?.copyWith(
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Save coordinates or Google Maps links of beaches, cafes, stays, and viewpoints for offline reference.',
                            textAlign: TextAlign.center,
                            style: theme.textTheme.bodyMedium?.copyWith(
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                          const SizedBox(height: 16),
                          FilledButton.icon(
                            onPressed: () => _showAddPlaceDialog(trip),
                            icon: const Icon(Icons.add_location_alt_outlined),
                            label: const Text('Pin first place'),
                          ),
                        ],
                      ),
                    ),
                  )
                : ListView(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
                    children: [
                      // Offline relative cluster map preview
                      Card(
                        key: const Key('offline_places_map_preview'),
                        child: Padding(
                          padding: const EdgeInsets.all(14),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Icon(
                                    Icons.map_outlined,
                                    size: 18,
                                    color: colorScheme.primary,
                                  ),
                                  const SizedBox(width: 8),
                                  Expanded(
                                    child: Text(
                                      'Offline Pin Plot (${places.length} pins)',
                                      style: theme.textTheme.titleSmall?.copyWith(
                                        fontWeight: FontWeight.bold,
                                      ),
                                    ),
                                  ),
                                  Text(
                                    '${places.where((p) => p.visited).length} visited',
                                    style: theme.textTheme.labelSmall?.copyWith(
                                      color: colorScheme.primary,
                                      fontWeight: FontWeight.bold,
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 10),
                              SizedBox(
                                height: 135,
                                width: double.infinity,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: CustomPaint(
                                    painter: _OfflinePinClusterPainter(
                                      places: places,
                                      gridColor: colorScheme.outlineVariant,
                                      pathColor: colorScheme.primary,
                                      visitedColor: Colors.green.shade600,
                                      plannedColor: colorScheme.secondary,
                                      bgColor: colorScheme.surfaceContainerLow,
                                      textColor: colorScheme.onPrimary,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      ...List.generate(places.length, (idx) {
                        final place = places[idx];
                        return Card(
                          key: Key('place_pin_card_${place.id}'),
                          margin: const EdgeInsets.only(bottom: 10),
                          child: Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  children: [
                                    CircleAvatar(
                                      radius: 16,
                                      backgroundColor: place.visited
                                          ? Colors.green.withValues(alpha: 0.16)
                                          : colorScheme.primaryContainer,
                                      child: Icon(
                                        _iconForCategory(place.category),
                                        size: 18,
                                        color: place.visited
                                            ? Colors.green.shade700
                                            : colorScheme.onPrimaryContainer,
                                      ),
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            '${idx + 1}. ${place.name}',
                                            style: theme.textTheme.titleSmall
                                                ?.copyWith(
                                              fontWeight: FontWeight.bold,
                                            ),
                                          ),
                                          Text(
                                            'Day ${place.dayNumber} • ${PlacePinCategory.fromKey(place.category).displayName} • ${place.formattedCoordinates}',
                                            style: theme.textTheme.bodySmall
                                                ?.copyWith(
                                              color: colorScheme.onSurfaceVariant,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                    FilterChip(
                                      label: Text(
                                        place.visited ? 'Visited' : 'Planned',
                                      ),
                                      selected: place.visited,
                                      visualDensity: VisualDensity.compact,
                                      onSelected: (v) => ref
                                          .read(tripPlaceRepositoryProvider)
                                          .toggleVisited(place.id, v),
                                    ),
                                  ],
                                ),
                                if (place.addressNote != null &&
                                    place.addressNote!.isNotEmpty) ...[
                                  const SizedBox(height: 6),
                                  Text(
                                    place.addressNote!,
                                    style: theme.textTheme.bodySmall,
                                  ),
                                ],
                                const SizedBox(height: 8),
                                Row(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    TextButton.icon(
                                      onPressed: () => _copyCoords(place),
                                      icon: const Icon(Icons.copy, size: 16),
                                      label: const Text('Copy coords'),
                                    ),
                                    TextButton.icon(
                                      key: Key('open_maps_place_${place.id}'),
                                      onPressed: () => _openInMaps(place),
                                      icon: const Icon(
                                        Icons.directions_outlined,
                                        size: 16,
                                      ),
                                      label: const Text('Google Maps'),
                                    ),
                                    IconButton(
                                      icon: const Icon(
                                        Icons.delete_outline,
                                        size: 18,
                                      ),
                                      tooltip: 'Delete pin',
                                      onPressed: () => ref
                                          .read(tripPlaceRepositoryProvider)
                                          .deletePlace(place.id),
                                    ),
                                  ],
                                ),
                              ],
                            ),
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

class _OfflinePinClusterPainter extends CustomPainter {
  final List<TripPlaceModel> places;
  final Color gridColor;
  final Color pathColor;
  final Color visitedColor;
  final Color plannedColor;
  final Color bgColor;
  final Color textColor;

  const _OfflinePinClusterPainter({
    required this.places,
    required this.gridColor,
    required this.pathColor,
    required this.visitedColor,
    required this.plannedColor,
    required this.bgColor,
    required this.textColor,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final bgPaint = Paint()..color = bgColor;
    canvas.drawRect(Offset.zero & size, bgPaint);

    // Subtle offline map grid lines
    final gridPaint = Paint()
      ..color = gridColor.withValues(alpha: 0.4)
      ..strokeWidth = 1;
    for (int i = 1; i < 4; i++) {
      final y = size.height * i / 4;
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
      final x = size.width * i / 4;
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }

    if (places.isEmpty) return;

    double minLat = places.first.latitude;
    double maxLat = places.first.latitude;
    double minLng = places.first.longitude;
    double maxLng = places.first.longitude;
    for (final p in places) {
      if (p.latitude < minLat) minLat = p.latitude;
      if (p.latitude > maxLat) maxLat = p.latitude;
      if (p.longitude < minLng) minLng = p.longitude;
      if (p.longitude > maxLng) maxLng = p.longitude;
    }

    final pad = 22.0;
    final usableW = max(1.0, size.width - pad * 2);
    final usableH = max(1.0, size.height - pad * 2);
    final latSpan = (maxLat - minLat).abs();
    final lngSpan = (maxLng - minLng).abs();

    final offsets = <Offset>[];
    for (final p in places) {
      final nx = lngSpan < 1e-5 ? 0.5 : (p.longitude - minLng) / lngSpan;
      final ny = latSpan < 1e-5 ? 0.5 : 1.0 - ((p.latitude - minLat) / latSpan);
      offsets.add(Offset(pad + nx * usableW, pad + ny * usableH));
    }

    if (offsets.length > 1) {
      final pathPaint = Paint()
        ..color = pathColor.withValues(alpha: 0.5)
        ..strokeWidth = 2
        ..style = PaintingStyle.stroke;
      final path = Path()..moveTo(offsets.first.dx, offsets.first.dy);
      for (int i = 1; i < offsets.length; i++) {
        path.lineTo(offsets[i].dx, offsets[i].dy);
      }
      canvas.drawPath(path, pathPaint);
    }

    for (int i = 0; i < offsets.length; i++) {
      final center = offsets[i];
      final pinPaint = Paint()
        ..color = places[i].visited ? visitedColor : plannedColor;
      canvas.drawCircle(center, 10, pinPaint);

      final tp = TextPainter(
        text: TextSpan(
          text: '${i + 1}',
          style: TextStyle(
            color: textColor,
            fontSize: 10,
            fontWeight: FontWeight.bold,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      tp.paint(canvas, center - Offset(tp.width / 2, tp.height / 2));
    }
  }

  @override
  bool shouldRepaint(covariant _OfflinePinClusterPainter oldDelegate) {
    return oldDelegate.places != places;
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

  const _AddPlaceDialog({required this.daysCount});

  @override
  State<_AddPlaceDialog> createState() => _AddPlaceDialogState();
}

class _AddPlaceDialogState extends State<_AddPlaceDialog> {
  final _nameController = TextEditingController();
  final _coordsController = TextEditingController();
  final _noteController = TextEditingController();
  String _category = PlacePinCategory.spot.key;
  int _dayNumber = 1;
  bool _visited = true;
  String? _error;

  @override
  void dispose() {
    _nameController.dispose();
    _coordsController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: const Text('Pin trip place'),
      content: SizedBox(
        width: 340,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              TextField(
                key: const Key('place_name_field'),
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                decoration: const InputDecoration(
                  labelText: 'Place name',
                  hintText: 'e.g. Chapora Fort',
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                key: const Key('place_coords_field'),
                controller: _coordsController,
                decoration: const InputDecoration(
                  labelText: 'Coordinates or Google Maps link',
                  hintText: '15.6054, 73.7366 or paste URL',
                ),
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: DropdownButtonFormField<String>(
                      initialValue: _category,
                      isExpanded: true,
                      decoration: const InputDecoration(
                        labelText: 'Category',
                        isDense: true,
                      ),
                      items: PlacePinCategory.values
                          .map(
                            (c) => DropdownMenuItem(
                              value: c.key,
                              child: Text(c.displayName),
                            ),
                          )
                          .toList(),
                      onChanged: (v) {
                        if (v != null) setState(() => _category = v);
                      },
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: DropdownButtonFormField<int>(
                      initialValue: _dayNumber,
                      decoration: const InputDecoration(
                        labelText: 'Day',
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
                ],
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _noteController,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(
                  labelText: 'Memory / note (optional)',
                  hintText: 'Best sunset point!',
                  isDense: true,
                ),
              ),
              const SizedBox(height: 6),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                title: const Text('Already visited', style: TextStyle(fontSize: 13)),
                value: _visited,
                onChanged: (v) => setState(() => _visited = v),
              ),
              if (_error != null)
                Text(
                  _error!,
                  style: TextStyle(
                    color: Theme.of(context).colorScheme.error,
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
          onPressed: () {
            final name = _nameController.text.trim();
            final coords = TripPlaceModel.parseCoordinates(
              _coordsController.text,
            );
            if (name.isEmpty) {
              setState(() => _error = 'Enter a place name');
              return;
            }
            if (coords == null) {
              setState(() {
                _error =
                    'Enter valid coordinates (e.g. 15.6054, 73.7366) or a Google Maps link';
              });
              return;
            }
            Navigator.of(context).pop(
              _NewPlaceInput(
                name: name,
                latitude: coords.$1,
                longitude: coords.$2,
                category: _category,
                dayNumber: _dayNumber,
                note: _noteController.text.trim(),
                visited: _visited,
              ),
            );
          },
          child: const Text('Save pin'),
        ),
      ],
    );
  }
}
