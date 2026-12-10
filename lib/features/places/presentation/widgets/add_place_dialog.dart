import 'dart:async';
import 'dart:math';

import 'package:flutter/material.dart';
import 'package:latlong2/latlong.dart' hide Path;

import '../../../../core/app_logger.dart';
import '../../domain/trip_place_model.dart';
import '../../services/place_lookup_service.dart';
import 'place_dialog_fields.dart';

class AddPlaceDialog extends StatefulWidget {
  final int daysCount;
  final String? defaultArea;
  final int initialDay;
  final bool initialVisited;
  final LatLng? initialLatLng;
  final (double, double)? biasLatLng;
  final String? apiKey;

  const AddPlaceDialog({
    super.key,
    required this.daysCount,
    this.defaultArea,
    this.initialDay = 1,
    this.initialVisited = true,
    this.initialLatLng,
    this.biasLatLng,
    this.apiKey,
  });

  @override
  State<AddPlaceDialog> createState() => _AddPlaceDialogState();
}

class _AddPlaceDialogState extends State<AddPlaceDialog> {
  final _nameController = TextEditingController();
  final _noteController = TextEditingController();
  final _coordsController = TextEditingController();

  String _category = PlacePinCategory.spot.key;
  late int _dayNumber;
  late bool _visited;
  Timer? _autocompleteDebounce;
  bool _isSearching = false;
  bool _isSaving = false;
  bool _isReverseGeocoding = false;
  bool _userEditedName = false;
  List<PlaceSearchCandidate> _searchResults = const [];
  PlaceSearchCandidate? _selectedCandidate;
  String? _searchNote;
  String? _error;

  @override
  void initState() {
    super.initState();
    _dayNumber = widget.initialDay.clamp(1, max(1, widget.daysCount));
    _visited = widget.initialVisited;
    if (widget.initialLatLng != null) {
      final p = widget.initialLatLng!;
      _coordsController.text =
          '${p.latitude.toStringAsFixed(5)}, ${p.longitude.toStringAsFixed(5)}';
      _resolveDroppedPinAsync(p);
    }
  }

  Future<void> _resolveDroppedPinAsync(LatLng point) async {
    setState(() => _isReverseGeocoding = true);
    try {
      final cand = await PlaceLookupService.reverseGeocode(
        point.latitude,
        point.longitude,
        apiKey: widget.apiKey,
      ).timeout(const Duration(seconds: 6));
      if (!mounted) return;
      if (cand != null && !_userEditedName && _nameController.text.trim().isEmpty) {
        _nameController.text = cand.shortName;
        if (cand.areaSummary.isNotEmpty) {
          _noteController.text = cand.areaSummary;
        }
      }
    } catch (e, st) {
      // Safe silent fallback if offline
      AppLogger.logError('Dropped pin reverse geocode failed', e, st);
    } finally {
      if (mounted) setState(() => _isReverseGeocoding = false);
    }
  }

  @override
  void dispose() {
    _autocompleteDebounce?.cancel();
    _nameController.dispose();
    _coordsController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _onNameChanged(String value) {
    _userEditedName = true;
    _selectedCandidate = null;
    _autocompleteDebounce?.cancel();
    final trimmed = value.trim();
    if (trimmed.length < 3 || _isSaving) {
      if (_searchResults.isNotEmpty || _searchNote != null) {
        setState(() {
          _searchResults = const [];
          _searchNote = null;
        });
      }
      return;
    }
    _autocompleteDebounce = Timer(const Duration(milliseconds: 350), () {
      if (mounted && _nameController.text.trim() == trimmed && !_isSaving) {
        _searchPlace(silentNoResults: true);
      }
    });
  }

  Future<void> _searchPlace({bool silentNoResults = false}) async {
    _autocompleteDebounce?.cancel();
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
      biasLat: widget.biasLatLng?.$1,
      biasLon: widget.biasLatLng?.$2,
      autocomplete: true,
      apiKey: widget.apiKey,
    );
    if (!mounted) return;

    setState(() {
      _isSearching = false;
      _searchResults = results;
      if (results.isEmpty && !silentNoResults) {
        _searchNote = (widget.apiKey == null || widget.apiKey!.trim().isEmpty)
            ? 'No matches in basic fallback search. Add a Geoapify API key in Map Layers, or tap Save / long-press the map.'
            : 'No online matches (or offline). Tap Save or long-press the map to pin!';
      }
    });
  }

  void _pickCandidate(PlaceSearchCandidate c) {
    _autocompleteDebounce?.cancel();
    setState(() {
      _selectedCandidate = c;
      _userEditedName = true;
      _nameController.text = c.shortName;
      _noteController.text = c.areaSummary;
      _coordsController.text =
          '${c.latitude.toStringAsFixed(5)}, ${c.longitude.toStringAsFixed(5)}';
      _searchResults = const [];
      _searchNote = null;
      _error = null;
    });
  }

  Future<void> _savePlace() async {
    _autocompleteDebounce?.cancel();
    final name = _nameController.text.trim();
    if (name.isEmpty) {
      setState(() => _error = 'Enter a place name');
      return;
    }

    double lat = 0.0;
    double lng = 0.0;
    var noteText = _noteController.text.trim();

    final optionalCoords = TripPlaceModel.parseCoordinates(
      _coordsController.text,
    );
    if (optionalCoords != null) {
      lat = optionalCoords.$1;
      lng = optionalCoords.$2;
    } else if (_selectedCandidate != null) {
      lat = _selectedCandidate!.latitude;
      lng = _selectedCandidate!.longitude;
    } else if (widget.initialLatLng != null) {
      lat = widget.initialLatLng!.latitude;
      lng = widget.initialLatLng!.longitude;
    } else {
      setState(() => _isSaving = true);
      try {
        final autoMatch = await PlaceLookupService.geocodeBestMatch(
          name,
          areaHint: noteText,
          destinationHint: widget.defaultArea,
          biasLat: widget.biasLatLng?.$1,
          biasLon: widget.biasLatLng?.$2,
          apiKey: widget.apiKey,
        ).timeout(const Duration(seconds: 8));
        if (autoMatch != null) {
          lat = autoMatch.latitude;
          lng = autoMatch.longitude;
          if (noteText.isEmpty) {
            noteText = autoMatch.areaSummary;
          }
        }
      } catch (e, st) {
        AppLogger.logError('Auto-geocode on save stop failed', e, st);
      }
    }

    if (!mounted) return;
    Navigator.of(context).pop(
      NewPlaceInput(
        name: name,
        latitude: lat,
        longitude: lng,
        category: _category,
        dayNumber: _dayNumber,
        note: noteText.isNotEmpty ? noteText : null,
        visited: _visited,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      title: Text(
        widget.initialLatLng != null ? 'Pin dropped location' : 'Add trip stop',
      ),
      content: SizedBox(
        width: 360,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (_isReverseGeocoding)
                const Padding(
                  padding: EdgeInsets.only(bottom: 8),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 14,
                        height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      SizedBox(width: 8),
                      Text(
                        'Detecting place name...',
                        style: TextStyle(fontSize: 12),
                      ),
                    ],
                  ),
                ),
              if ((widget.apiKey == null || widget.apiKey!.trim().isEmpty) &&
                  _searchNote == null &&
                  _searchResults.isEmpty &&
                  widget.initialLatLng == null)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Map API key not set — basic OpenStreetMap search fallback is active.',
                    style: TextStyle(
                      fontSize: 11,
                      color: theme.colorScheme.onSurfaceVariant,
                    ),
                  ),
                ),
              TextField(
                key: const Key('place_name_field'),
                controller: _nameController,
                textCapitalization: TextCapitalization.words,
                onChanged: _onNameChanged,
                decoration: InputDecoration(
                  labelText: 'Place name *',
                  hintText: 'Type place name (live suggestions)...',
                  suffixIcon: IconButton(
                    key: const Key('search_place_map_btn'),
                    tooltip: 'Search location on map',
                    onPressed:
                        (_isSearching || _isSaving) ? null : () => _searchPlace(),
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
                PlaceSearchCandidateList(
                  results: _searchResults,
                  onPick: _pickCandidate,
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
              PlaceCategoryPicker(
                selectedCategory: _category,
                onSelected: (cat) => setState(() => _category = cat),
              ),
              const SizedBox(height: 10),
              PlaceDayVisitedRow(
                daysCount: widget.daysCount,
                dayNumber: _dayNumber,
                visited: _visited,
                onDayChanged: (d) => setState(() => _dayNumber = d),
                onVisitedChanged: (v) => setState(() => _visited = v),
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
                      hintText: 'Auto-detected online when left blank',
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
          onPressed: _isSaving ? null : () => Navigator.of(context).pop(),
          child: const Text('Cancel'),
        ),
        FilledButton(
          key: const Key('confirm_add_place_pin_btn'),
          onPressed: _isSaving ? null : _savePlace,
          child: _isSaving
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: Colors.white,
                  ),
                )
              : const Text('Save stop'),
        ),
      ],
    );
  }
}
