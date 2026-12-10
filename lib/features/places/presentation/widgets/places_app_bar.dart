import 'package:flutter/material.dart';

import '../../services/cached_tile_provider.dart';

class PlacesScreenAppBar extends StatelessWidget implements PreferredSizeWidget {
  final String tripName;
  final MapTileStyle mapStyle;
  final bool importingItinerary;
  final VoidCallback onOpenKeyDialog;
  final ValueChanged<MapTileStyle> onSelectStyle;
  final VoidCallback onImportItinerary;

  const PlacesScreenAppBar({
    super.key,
    required this.tripName,
    required this.mapStyle,
    required this.importingItinerary,
    required this.onOpenKeyDialog,
    required this.onSelectStyle,
    required this.onImportItinerary,
  });

  @override
  Size get preferredSize => const Size.fromHeight(kToolbarHeight);

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return AppBar(
      title: Text('$tripName • Map & Stops'),
      actions: [
        PopupMenuButton<String>(
          key: const Key('map_style_menu_btn'),
          tooltip: 'Map style & API',
          icon: const Icon(Icons.layers_outlined),
          onSelected: (value) {
            if (value == 'api_key') {
              onOpenKeyDialog();
              return;
            }
            final chosen = MapTileStyle.values.firstWhere(
              (s) => s.name == value,
              orElse: () => mapStyle,
            );
            onSelectStyle(chosen);
          },
          itemBuilder: (_) => [
            ...MapTileStyle.values.map(
              (s) => PopupMenuItem<String>(
                value: s.name,
                child: Row(
                  children: [
                    Icon(
                      s == mapStyle
                          ? Icons.radio_button_checked
                          : Icons.radio_button_off,
                      size: 18,
                      color: colorScheme.primary,
                    ),
                    const SizedBox(width: 8),
                    Text(s.label),
                  ],
                ),
              ),
            ),
            const PopupMenuDivider(),
            const PopupMenuItem<String>(
              value: 'api_key',
              child: Row(
                children: [
                  Icon(Icons.key_rounded, size: 18),
                  SizedBox(width: 8),
                  Text('Geoapify API Key'),
                ],
              ),
            ),
          ],
        ),
        IconButton(
          key: const Key('import_itinerary_places_btn'),
          tooltip: 'Sync from Itinerary',
          icon: importingItinerary
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.playlist_add_check_rounded),
          onPressed: importingItinerary ? null : onImportItinerary,
        ),
      ],
    );
  }
}
