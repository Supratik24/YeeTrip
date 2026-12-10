import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../services/map_api_config.dart';

/// Prompts the user to configure or clear an optional Geoapify API key.
/// Returns `true` when the user saved a change.
Future<bool> showGeoapifyKeyDialog(BuildContext context, WidgetRef ref) async {
  final controller = TextEditingController(
    text: ref.read(geoapifyApiKeyProvider) ?? '',
  );
  final action = await showDialog<String?>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: const Text('Geoapify Map API Key'),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Optional: enter a Geoapify key for HD Street/Dark tiles and fast autocomplete, or leave blank to use standard OpenStreetMap.',
            style: TextStyle(fontSize: 12),
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('geoapify_api_key_field'),
            controller: controller,
            decoration: const InputDecoration(
              labelText: 'Geoapify API Key',
              hintText: 'Paste key or leave blank for fallback',
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(ctx).pop(null),
          child: const Text('Cancel'),
        ),
        FilledButton(
          onPressed: () => Navigator.of(ctx).pop(controller.text),
          child: const Text('Save'),
        ),
      ],
    ),
  );
  controller.dispose();
  if (action != null && context.mounted) {
    await ref.read(geoapifyApiKeyProvider.notifier).setKey(action);
    return true;
  }
  return false;
}

class MissingMapApiKeyBanner extends StatelessWidget {
  final VoidCallback onTap;

  const MissingMapApiKeyBanner({
    super.key,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 2, 12, 2),
      child: Material(
        key: const Key('missing_map_api_key_banner'),
        color: scheme.secondaryContainer.withValues(alpha: 0.65),
        borderRadius: BorderRadius.circular(10),
        child: InkWell(
          borderRadius: BorderRadius.circular(10),
          onTap: onTap,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
            child: Row(
              children: [
                Icon(
                  Icons.info_outline_rounded,
                  size: 16,
                  color: scheme.onSecondaryContainer,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Map API key not set — using basic OpenStreetMap fallback. Tap to add a Geoapify key.',
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSecondaryContainer,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                const SizedBox(width: 4),
                Icon(
                  Icons.chevron_right_rounded,
                  size: 16,
                  color: scheme.onSecondaryContainer,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
