import 'dart:io';

import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';

import 'receipt_preview_dialog.dart';

class ScanReceiptBannerCard extends StatelessWidget {
  final VoidCallback onScanBill;

  const ScanReceiptBannerCard({
    super.key,
    required this.onScanBill,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: theme.colorScheme.primaryContainer.withValues(alpha: 0.4),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.primary.withValues(alpha: 0.2),
        ),
      ),
      child: Row(
        children: [
          Icon(Icons.receipt_long, color: theme.colorScheme.primary),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Have a bill or receipt?',
                  style: theme.textTheme.labelMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
                ),
                Text(
                  'Scan to auto-fill amount & details',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          FilledButton.tonalIcon(
            key: const Key('scan_bill_banner_button'),
            onPressed: onScanBill,
            icon: const Icon(Icons.document_scanner, size: 16),
            label: const Text('Scan Bill'),
            style: FilledButton.styleFrom(
              visualDensity: VisualDensity.compact,
            ),
          ),
        ],
      ),
    );
  }
}

class ReceiptAttachmentCard extends StatelessWidget {
  final String? receiptImagePath;
  final String titleText;
  final VoidCallback onRemove;
  final ValueChanged<ImageSource> onPickPhoto;

  const ReceiptAttachmentCard({
    super.key,
    required this.receiptImagePath,
    required this.titleText,
    required this.onRemove,
    required this.onPickPhoto,
  });

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasFile = receiptImagePath != null &&
        receiptImagePath!.isNotEmpty &&
        File(receiptImagePath!).existsSync();
    final dialogTitle =
        titleText.trim().isNotEmpty ? titleText.trim() : 'Attached Bill';

    return Container(
      key: const Key('receipt_attachment_card'),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: theme.colorScheme.surfaceContainerLow,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: theme.colorScheme.outlineVariant,
        ),
      ),
      child: Row(
        children: [
          if (hasFile)
            GestureDetector(
              onTap: () => ReceiptPreviewDialog.show(
                context,
                imagePath: receiptImagePath!,
                title: dialogTitle,
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(8),
                child: Image.file(
                  File(receiptImagePath!),
                  width: 52,
                  height: 52,
                  fit: BoxFit.cover,
                ),
              ),
            )
          else
            Container(
              width: 44,
              height: 44,
              decoration: BoxDecoration(
                color: theme.colorScheme.primary.withValues(alpha: 0.1),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(
                Icons.receipt_outlined,
                color: theme.colorScheme.primary,
              ),
            ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  hasFile
                      ? 'Bill photo attached'
                      : 'Attach bill proof (optional)',
                  style: theme.textTheme.labelLarge?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
                Text(
                  hasFile
                      ? 'Tap thumbnail to zoom & inspect'
                      : 'Keep a photo with this expense',
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          if (hasFile) ...[
            IconButton(
              key: const Key('view_attached_receipt_btn'),
              icon: const Icon(Icons.visibility_outlined),
              tooltip: 'View bill photo',
              onPressed: () => ReceiptPreviewDialog.show(
                context,
                imagePath: receiptImagePath!,
                title: dialogTitle,
              ),
            ),
            IconButton(
              key: const Key('remove_attached_receipt_btn'),
              icon: const Icon(Icons.close),
              tooltip: 'Remove bill photo',
              onPressed: onRemove,
            ),
          ] else ...[
            IconButton(
              key: const Key('attach_receipt_camera_btn'),
              icon: const Icon(Icons.camera_alt_outlined),
              tooltip: 'Take bill photo',
              onPressed: () => onPickPhoto(ImageSource.camera),
            ),
            IconButton(
              key: const Key('attach_receipt_gallery_btn'),
              icon: const Icon(Icons.photo_library_outlined),
              tooltip: 'Pick bill from gallery',
              onPressed: () => onPickPhoto(ImageSource.gallery),
            ),
          ],
        ],
      ),
    );
  }
}
