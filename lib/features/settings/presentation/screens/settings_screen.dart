import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import 'package:share_plus/share_plus.dart';

import '../../../../core/auth/auth_providers.dart';
import '../../../../core/locale_provider.dart';
import '../../../../core/money.dart';
import '../../../../core/notifications/notification_providers.dart';
import '../../../../core/services/home_widget_service.dart';
import '../../../../core/services/payment_listener_provider.dart';
import '../../../../core/theme_provider.dart';
import '../../../../core/widgets/responsive_center.dart';
import '../../../../data/providers.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../auth/presentation/widgets/auth_modal.dart';
import '../../../auth/presentation/widgets/edit_profile_dialog.dart';
import '../../../dashboard/presentation/widgets/trip_share_card_sheet.dart';
import '../../../sync/presentation/widgets/cloud_sync_sheet.dart';
import '../../../trips/domain/trip_model.dart';
import '../../../trips/services/scheduled_backup_service.dart';
import '../../../trips/services/trip_backup_service.dart';
import '../../services/csv_exporter.dart';

/// Settings screen for YeeTrip: exports trip expenses to CSV and provides app information.
class SettingsScreen extends ConsumerStatefulWidget {
  final TripWithDetails trip;

  const SettingsScreen({
    super.key,
    required this.trip,
  });

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  bool _isExporting = false;

  Future<void> _handleExport() async {
    final expensesAsync = ref.read(tripExpensesProvider(widget.trip.id));
    final expenses = expensesAsync.value ?? [];

    if (expenses.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No expenses logged yet to export.'),
          behavior: SnackBarBehavior.floating,
        ),
      );
      return;
    }

    setState(() => _isExporting = true);
    try {
      await CsvExporter.exportAndShare(
        trip: widget.trip,
        expenses: expenses,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to export CSV: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isExporting = false);
      }
    }
  }

  bool _isBackingUp = false;

  Future<void> _handleBackupJson() async {
    final expensesAsync = ref.read(tripExpensesProvider(widget.trip.id));
    final expenses = expensesAsync.value ?? [];

    setState(() => _isBackingUp = true);
    try {
      final itinerary = await ref
          .read(itineraryRepositoryProvider)
          .getItinerary(widget.trip.id);
      final photos = await ref
          .read(tripPhotoRepositoryProvider)
          .getPhotos(widget.trip.id);
      await TripBackupService.exportAndShareBackup(
        trip: widget.trip,
        expenses: expenses,
        itinerary: itinerary,
        photos: photos,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to backup trip: $e'),
            backgroundColor: Theme.of(context).colorScheme.error,
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) {
        setState(() => _isBackingUp = false);
      }
    }
  }

  Future<void> _handleRestoreJson() async {
    final textController = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Restore trip from backup'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: double.infinity,
                child: FilledButton.tonalIcon(
                  key: const Key('pick_backup_file_btn'),
                  icon: const Icon(Icons.folder_open),
                  label: const Text('Choose .json backup file'),
                  onPressed: () async {
                    try {
                      final picked = await FilePicker.pickFiles(
                        type: FileType.custom,
                        allowedExtensions: const ['json'],
                      );
                      if (picked.isEmpty) return;
                      final file = picked.first;
                      final jsonContent = await file.xFile.readAsString();
                      if (jsonContent.trim().isNotEmpty) {
                        textController.text = jsonContent;
                        if (ctx.mounted) {
                          Navigator.of(ctx).pop(true);
                        }
                      }
                    } catch (e) {
                      if (ctx.mounted) {
                        ScaffoldMessenger.of(ctx).showSnackBar(
                          SnackBar(content: Text('Could not read file: $e')),
                        );
                      }
                    }
                  },
                ),
              ),
              const SizedBox(height: 12),
              const Text(
                'Or paste the contents of a .yeetrip.json backup below:',
                style: TextStyle(fontSize: 12),
              ),
              const SizedBox(height: 8),
              TextField(
                key: const Key('restore_trip_json_field'),
                controller: textController,
                maxLines: 5,
                decoration: const InputDecoration(
                  hintText: '{\n  "version": 1,\n  "trip": { ... }\n}',
                  border: OutlineInputBorder(),
                  isDense: true,
                ),
                style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            key: const Key('confirm_restore_btn'),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Restore'),
          ),
        ],
      ),
    );

    if (confirmed == true && textController.text.trim().isNotEmpty) {
      try {
        final backupService = ref.read(tripBackupServiceProvider);
        final newTripId =
            await backupService.restoreTripFromJson(textController.text);
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              content: Text('Trip restored successfully!'),
              behavior: SnackBarBehavior.floating,
            ),
          );
          context.push('/trips/$newTripId');
        }
      } catch (e) {
        if (mounted) {
          showDialog(
            context: context,
            builder: (ctx) => AlertDialog(
              title: const Text('Restore Failed'),
              content: Text('Could not restore trip: $e'),
              actions: [
                FilledButton(
                  onPressed: () => Navigator.of(ctx).pop(),
                  child: const Text('OK'),
                ),
              ],
            ),
          );
        }
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final l10n = AppLocalizations.of(context);
    final activeLocale = ref.watch(appLocaleProvider);
    final expensesAsync = ref.watch(tripExpensesProvider(widget.trip.id));
    final expenseCount = expensesAsync.value?.length ?? 0;

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n?.settingsTab ?? 'Settings'),
      ),
      body: ResponsiveCenter(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            // Account & Cloud Profile Card
            _buildAccountCard(context, ref),
            const SizedBox(height: 16),

            // Trip Summary Card
          Card(
            elevation: 0,
            color: colorScheme.surfaceContainerHighest.withValues(alpha: 0.5),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.flight_takeoff, color: colorScheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.trip.name,
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                      IconButton(
                        key: const Key('edit_trip_summary_btn'),
                        icon: const Icon(Icons.edit_outlined, size: 20),
                        tooltip: l10n?.editTripDetails ?? 'Edit trip details',
                        onPressed: () => context.push('/trips/${widget.trip.id}/edit'),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  _buildDetailRow(
                    context,
                    l10n?.totalBudget ?? 'Total budget',
                    '${Money.formatAmount(widget.trip.totalBudgetPaise, currencyCode: widget.trip.currency)} (${widget.trip.currency})',
                  ),
                  const SizedBox(height: 6),
                  _buildDetailRow(
                    context,
                    l10n?.duration ?? 'Duration',
                    '${widget.trip.days} ${widget.trip.days == 1 ? (l10n?.day ?? "day") : (l10n?.days ?? "days")}',
                  ),
                  const SizedBox(height: 6),
                  _buildDetailRow(
                    context,
                    l10n?.travelers ?? 'Travelers',
                    '${widget.trip.travelers.length} (${widget.trip.travelers.map((t) => t.name).join(", ")})',
                  ),
                  const SizedBox(height: 6),
                  _buildDetailRow(
                    context,
                    l10n?.loggedExpenses ?? 'Logged expenses',
                    '$expenseCount ${l10n?.recorded ?? "recorded"}',
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('edit_trip_and_travelers_btn'),
                      onPressed: () => context.push('/trips/${widget.trip.id}/edit'),
                      icon: const Icon(Icons.edit_outlined, size: 18),
                      label: Text(l10n?.editTripAndTravelers ?? 'Edit trip & travelers'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Cloud Collaboration & Sync Card
          Card(
            key: const Key('cloud_sync_card'),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.cloud_sync, color: colorScheme.primary),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          'Cloud Sync & Collaboration',
                          style: theme.textTheme.titleMedium?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    'Collaborate with group members via a 6-character Invite Code. Works offline with deterministic sync.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 12),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('open_cloud_sync_sheet_btn'),
                      onPressed: () => showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: Colors.transparent,
                        builder: (_) => CloudSyncSheet(trip: widget.trip),
                      ),
                      icon: const Icon(Icons.share, size: 18),
                      label: const Text('Manage Cloud Sync & Code'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Notifications & Reminders Card
          _buildNotificationsCard(context, ref),
          const SizedBox(height: 16),

          // Language Selector Card
          Card(
            key: const Key('language_card'),
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.language, color: colorScheme.primary),
                      const SizedBox(width: 8),
                      Text(
                        l10n?.language ?? 'Language',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Text(
                    l10n?.languageSubtitle ?? 'Select your preferred display language',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: SegmentedButton<String>(
                      key: const Key('language_segmented_button'),
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment<String>(
                          value: 'en',
                          label: Text(l10n?.english ?? 'English'),
                        ),
                        ButtonSegment<String>(
                          value: 'hi',
                          label: Text(l10n?.hindi ?? 'हिन्दी (Hindi)'),
                        ),
                      ],
                      selected: {
                        activeLocale?.languageCode == 'hi' ? 'hi' : 'en',
                      },
                      onSelectionChanged: (selectedSet) {
                        final selectedCode = selectedSet.first;
                        ref.read(appLocaleProvider.notifier).setLanguage(
                              selectedCode == 'hi'
                                  ? AppLanguage.hindi
                                  : AppLanguage.english,
                            );
                      },
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Appearance / Dark Mode Toggle Card
          _buildAppearanceCard(context, ref),
          const SizedBox(height: 16),

          // Data Export Card
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(Icons.file_download_outlined, color: colorScheme.primary),
                      const SizedBox(width: 8),
                      Text(
                        l10n?.dataExport ?? 'Data export',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n?.dataExportDesc(widget.trip.name) ??
                        'Export all logged expenses for "${widget.trip.name}" as an RFC 4180 compliant CSV file.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 16),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      onPressed: _isExporting ? null : _handleExport,
                      icon: _isExporting
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.share_outlined),
                      label: Text(
                        _isExporting
                            ? (l10n?.exporting ?? 'Exporting...')
                            : (l10n?.exportAndShareCsv ?? 'Export & share CSV'),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const Key('backup_trip_json_btn'),
                      onPressed: _isBackingUp ? null : _handleBackupJson,
                      icon: _isBackingUp
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.archive_outlined),
                      label: Text(
                        _isBackingUp ? 'Creating backup...' : 'Backup trip (.json)',
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.tonalIcon(
                      key: const Key('settings_share_card_btn'),
                      onPressed: () => TripShareCardSheet.show(
                        context,
                        trip: widget.trip,
                        expenses: expensesAsync.value ?? const [],
                      ),
                      icon: const Icon(Icons.ios_share_rounded),
                      label: const Text('Share Trip Summary Card'),
                    ),
                  ),
                  const SizedBox(height: 10),
                  SizedBox(
                    width: double.infinity,
                    child: OutlinedButton.icon(
                      key: const Key('restore_trip_from_settings_btn'),
                      onPressed: _handleRestoreJson,
                      icon: const Icon(Icons.unarchive_outlined),
                      label: const Text('Restore trip from backup'),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // About YeeTrip Card
          Card(
            elevation: 0,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: colorScheme.outlineVariant),
            ),
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: Image.asset(
                          'assets/images/logo_transparent.png',
                          width: 32,
                          height: 32,
                          errorBuilder: (_, _, _) => Icon(Icons.wallet, color: colorScheme.primary, size: 28),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        l10n?.aboutYeeTrip ?? 'About YeeTrip',
                        style: theme.textTheme.titleMedium?.copyWith(
                          fontWeight: FontWeight.bold,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Text(
                    l10n?.aboutYeeTripDesc ??
                        'YeeTrip is an offline-first group trip budget and expense-splitting app crafted specifically for Indian travelers.',
                    style: theme.textTheme.bodyMedium,
                  ),
                  const SizedBox(height: 12),
                  _buildFeaturePoint(
                    context,
                    Icons.offline_pin_outlined,
                    l10n?.offlinePrivate ?? '100% Offline & Private',
                    l10n?.offlinePrivateDesc ??
                        'All trip data and expenses remain strictly on this phone. No accounts or internet required.',
                  ),
                  const SizedBox(height: 8),
                  _buildFeaturePoint(
                    context,
                    Icons.currency_rupee,
                    l10n?.precisionTitle ?? 'Exact Integer Paise Precision',
                    l10n?.precisionDesc ??
                        'Calculated in exact integer paise to prevent floating-point rounding errors. Formatted in standard Indian numbering (₹1,00,000).',
                  ),
                  const SizedBox(height: 8),
                  _buildFeaturePoint(
                    context,
                    Icons.handshake_outlined,
                    l10n?.settlementTitle ?? 'Minimum Transactions Settlement',
                    l10n?.settlementDesc ??
                        'Greedy balance netting algorithm calculates the fewest peer-to-peer transfers to settle all trip debts.',
                  ),
                  const SizedBox(height: 16),
                  Divider(color: colorScheme.outlineVariant),
                  const SizedBox(height: 8),
                  Center(
                    child: Column(
                      children: [
                        Text(
                          'YeeTrip Core v1.0.0 • Offline Edition',
                          style: theme.textTheme.labelMedium?.copyWith(
                            color: colorScheme.onSurfaceVariant,
                          ),
                        ),
                        const SizedBox(height: 6),
                        TextButton.icon(
                          key: const Key('replay_splash_animation_btn'),
                          onPressed: () => context.push('/splash'),
                          icon: const Icon(Icons.play_circle_outline, size: 16),
                          label: const Text('Replay intro animation'),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 16),

          // Scheduled Cloud / Drive Backup Card
          _buildScheduledBackupCard(context, ref),
          const SizedBox(height: 16),

          // Android Home Screen Widget Card
          _buildHomeWidgetCard(context, ref),
          const SizedBox(height: 16),

          // GPay / Apple Pay / UPI Auto-Log Notification Listener Card
          _buildPaymentAutoLogCard(context, ref),
        ],
      ),
    ),
  );
  }

  Widget _buildAccountCard(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final authState = ref.watch(authStateProvider).value ?? ref.watch(authServiceProvider).currentState;
    final user = authState.user;

    return Card(
      key: const Key('account_profile_card'),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: user == null
            ? Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: Colors.amber.shade100,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Icon(Icons.person_outline, color: Colors.amber.shade900, size: 22),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Guest User',
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                            ),
                            Text(
                              'Local offline mode',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 10),
                  Text(
                    'Sign in or create an account to backup your trips to cloud and link your traveler profile across trips.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: colorScheme.onSurfaceVariant,
                    ),
                  ),
                  const SizedBox(height: 14),
                  SizedBox(
                    width: double.infinity,
                    child: FilledButton.icon(
                      key: const Key('open_auth_modal_btn'),
                      onPressed: () => showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: Colors.transparent,
                        builder: (_) => const AuthModal(),
                      ),
                      icon: const Icon(Icons.login, size: 18),
                      label: const Text('Sign In / Create Account'),
                    ),
                  ),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      CircleAvatar(
                        radius: 22,
                        backgroundColor: colorScheme.primaryContainer,
                        child: Text(
                          user.displayName.isNotEmpty ? user.displayName[0].toUpperCase() : 'U',
                          style: TextStyle(
                            fontSize: 18,
                            fontWeight: FontWeight.bold,
                            color: colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              user.displayName,
                              style: theme.textTheme.titleMedium?.copyWith(
                                fontWeight: FontWeight.bold,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                            Text(
                              user.email ?? user.phoneNumber ?? 'Authenticated User',
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: colorScheme.onSurfaceVariant,
                              ),
                              overflow: TextOverflow.ellipsis,
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  if (user.defaultUpiVpa != null && user.defaultUpiVpa!.isNotEmpty) ...[
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.green.shade50,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: Colors.green.shade200),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.account_balance, size: 14, color: Colors.green.shade800),
                          const SizedBox(width: 6),
                          Text(
                            'UPI: ${user.defaultUpiVpa}',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.bold,
                              color: Colors.green.shade900,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                  const SizedBox(height: 14),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          key: const Key('edit_profile_btn'),
                          onPressed: () => showDialog(
                            context: context,
                            builder: (_) => EditProfileDialog(user: user),
                          ),
                          icon: const Icon(Icons.edit, size: 16),
                          label: const Text('Edit Profile'),
                        ),
                      ),
                      const SizedBox(width: 8),
                      OutlinedButton.icon(
                        key: const Key('sign_out_btn'),
                        onPressed: () => ref.read(authServiceProvider).signOut(),
                        icon: const Icon(Icons.logout, size: 16),
                        label: const Text('Sign Out'),
                      ),
                    ],
                  ),
                ],
              ),
      ),
    );
  }

  Widget _buildDetailRow(BuildContext context, String label, String value) {
    final theme = Theme.of(context);
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Text(
          label,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: Text(
            value,
            style: theme.textTheme.bodyMedium?.copyWith(
              fontWeight: FontWeight.w600,
            ),
            textAlign: TextAlign.end,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ],
    );
  }

  Widget _buildFeaturePoint(
    BuildContext context,
    IconData icon,
    String title,
    String description,
  ) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(icon, size: 20, color: colorScheme.primary),
        const SizedBox(width: 10),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                title,
                style: theme.textTheme.bodyMedium?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 2),
              Text(
                description,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: colorScheme.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildNotificationsCard(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final prefs = ref.watch(notificationPreferencesProvider);
    final notifier = ref.read(notificationPreferencesProvider.notifier);

    return Card(
      key: const Key('notifications_settings_card'),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.notifications_active_outlined,
                    color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Notifications & Reminders',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Local offline alerts for trip starts, budget limits, and unsettled debts.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Trip start reminders'),
              subtitle: const Text('1 day before departure'),
              value: prefs.tripStartReminders,
              onChanged: (v) => notifier.updatePreferences(
                prefs.copyWith(tripStartReminders: v),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Budget burn alerts'),
              subtitle: const Text('Alert at 80% and 100% spend'),
              value: prefs.budgetBurnAlerts,
              onChanged: (v) => notifier.updatePreferences(
                prefs.copyWith(budgetBurnAlerts: v),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Settlement reminders'),
              subtitle: const Text('Remind about unsettled balances'),
              value: prefs.settlementReminders,
              onChanged: (v) => notifier.updatePreferences(
                prefs.copyWith(settlementReminders: v),
              ),
            ),
            const SizedBox(height: 4),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                key: const Key('test_notification_btn'),
                onPressed: () async {
                  await ref
                      .read(tripNotificationServiceProvider)
                      .sendInstantAlert(
                        title: 'YeeTrip Reminder • ${widget.trip.name}',
                        body:
                            'Budget ${Money.formatAmount(widget.trip.remainingBudgetPaise.abs(), currencyCode: widget.trip.currency)} ${widget.trip.remainingBudgetPaise < 0 ? "over" : "left"} • ${widget.trip.days} days',
                      );
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Notification reminder triggered!'),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.notifications_outlined, size: 18),
                label: const Text('Send test notification'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildAppearanceCard(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final themeMode = ref.watch(appThemeModeProvider);

    return Card(
      key: const Key('appearance_settings_card'),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.dark_mode_outlined, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Appearance',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Choose System, Light, or Dark mode independently of your phone settings.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 14),
            SizedBox(
              width: double.infinity,
              child: SegmentedButton<ThemeMode>(
                key: const Key('theme_mode_segmented_button'),
                showSelectedIcon: false,
                segments: const [
                  ButtonSegment<ThemeMode>(
                    value: ThemeMode.system,
                    icon: Icon(Icons.brightness_auto_outlined, size: 16),
                    label: Text('System'),
                  ),
                  ButtonSegment<ThemeMode>(
                    value: ThemeMode.light,
                    icon: Icon(Icons.light_mode_outlined, size: 16),
                    label: Text('Light'),
                  ),
                  ButtonSegment<ThemeMode>(
                    value: ThemeMode.dark,
                    icon: Icon(Icons.dark_mode_outlined, size: 16),
                    label: Text('Dark'),
                  ),
                ],
                selected: {themeMode},
                onSelectionChanged: (selectedSet) {
                  ref
                      .read(appThemeModeProvider.notifier)
                      .setThemeMode(selectedSet.first);
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildScheduledBackupCard(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final backupPrefs = ref.watch(scheduledBackupProvider);
    final backupNotifier = ref.read(scheduledBackupProvider.notifier);

    return Card(
      key: const Key('scheduled_backup_card'),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.backup_outlined, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Scheduled Cloud / Drive Backup',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Auto-saves rolling .yeetrip.json archives on your cadence and lets you send snapshots straight to Google Drive or iCloud Files.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 6),
            SwitchListTile.adaptive(
              key: const Key('scheduled_backup_switch'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Enable scheduled snapshots'),
              subtitle: Text(
                backupPrefs.lastStatus ??
                    (backupPrefs.lastBackupAt != null
                        ? 'Last saved ${backupPrefs.lastBackupAt}'
                        : 'No scheduled snapshot yet'),
              ),
              value: backupPrefs.enabled,
              onChanged: (v) => backupNotifier.updatePreferences(
                backupPrefs.copyWith(enabled: v),
              ),
            ),
            const SizedBox(height: 8),
            SegmentedButton<BackupCadence>(
              key: const Key('backup_cadence_segmented'),
              showSelectedIcon: false,
              segments: BackupCadence.values
                  .map(
                    (c) => ButtonSegment<BackupCadence>(
                      value: c,
                      label: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(c.label),
                      ),
                    ),
                  )
                  .toList(),
              selected: {backupPrefs.cadence},
              onSelectionChanged: (s) => backupNotifier.updatePreferences(
                backupPrefs.copyWith(cadence: s.first),
              ),
            ),
            const SizedBox(height: 10),
            DropdownButtonFormField<BackupCloudTarget>(
              initialValue: backupPrefs.target,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Destination target',
                isDense: true,
              ),
              items: BackupCloudTarget.values
                  .map(
                    (t) => DropdownMenuItem(
                      value: t,
                      child: Text(t.label),
                    ),
                  )
                  .toList(),
              onChanged: (t) {
                if (t != null) {
                  backupNotifier.updatePreferences(
                    backupPrefs.copyWith(target: t),
                  );
                }
              },
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const Key('run_scheduled_backup_now_btn'),
                    onPressed: () async {
                      try {
                        await backupNotifier.backupTripNow(widget.trip);
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            const SnackBar(
                              content: Text('Scheduled backup snapshot saved!'),
                              behavior: SnackBarBehavior.floating,
                            ),
                          );
                        }
                      } catch (e) {
                        if (context.mounted) {
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(content: Text('Backup snapshot failed: $e')),
                          );
                        }
                      }
                    },
                    icon: const Icon(Icons.save_alt, size: 18),
                    label: const Text('Snapshot now'),
                  ),
                ),
                if (backupPrefs.lastSnapshotPath != null) ...[
                  const SizedBox(width: 8),
                  OutlinedButton.icon(
                    onPressed: () => SharePlus.instance.share(
                      ShareParams(
                        files: [XFile(backupPrefs.lastSnapshotPath!)],
                        subject: '${widget.trip.name} YeeTrip Backup',
                      ),
                    ),
                    icon: const Icon(Icons.cloud_upload_outlined, size: 18),
                    label: const Text('Send to Drive'),
                  ),
                ],
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildHomeWidgetCard(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final snapshot = HomeWidgetSnapshot.fromTrip(widget.trip);

    return Card(
      key: const Key('home_widget_settings_card'),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.widgets_outlined, color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Android Home Screen Widget',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Pin a live trip card on your Android home screen showing burn progress and days left.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            // Live Widget Preview
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: colorScheme.primaryContainer.withValues(alpha: 0.35),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(
                  color: colorScheme.primary.withValues(alpha: 0.3),
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text(
                          'Pinned: ${snapshot.tripName}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Chip(
                        visualDensity: VisualDensity.compact,
                        label: Text(snapshot.daysLeftLabel),
                      ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    '${snapshot.spentFormatted} / ${snapshot.budgetFormatted} • ${snapshot.statusLabel}',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: LinearProgressIndicator(
                      value: (snapshot.percentUsed / 100.0).clamp(0.0, 1.0),
                      minHeight: 7,
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: FilledButton.tonalIcon(
                key: const Key('pin_home_widget_btn'),
                onPressed: () async {
                  final client = ref.read(homeWidgetClientProvider);
                  await client.updateWidget(snapshot);
                  final pinned = await client.requestPinWidget();
                  if (context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        content: Text(
                          pinned
                              ? 'Home widget updated! Confirm pin on your Android launcher.'
                              : 'Synced widget data! Long-press home screen → Widgets → YeeTrip on Android.',
                        ),
                        behavior: SnackBarBehavior.floating,
                      ),
                    );
                  }
                },
                icon: const Icon(Icons.push_pin_outlined, size: 18),
                label: const Text('Sync & Pin Home Widget'),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPaymentAutoLogCard(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final colorScheme = theme.colorScheme;
    final pendingCount = ref.watch(detectedPaymentsProvider).length;

    return Card(
      key: const Key('payment_autolog_settings_card'),
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: BorderSide(color: colorScheme.outlineVariant),
      ),
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(Icons.notifications_paused_outlined,
                    color: colorScheme.primary),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'GPay / UPI / Apple Pay Auto-Log',
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
                if (pendingCount > 0)
                  Chip(
                    visualDensity: VisualDensity.compact,
                    label: Text('$pendingCount ready'),
                  ),
              ],
            ),
            const SizedBox(height: 6),
            Text(
              'Detects outgoing GPay, PhonePe, Paytm, or Wallet payment notifications/SMS and suggests 1-tap expense entries.',
              style: theme.textTheme.bodySmall?.copyWith(
                color: colorScheme.onSurfaceVariant,
              ),
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    key: const Key('open_notif_listener_settings_btn'),
                    onPressed: () => ref
                        .read(paymentListenerServiceProvider)
                        .openNotificationListenerSettings(),
                    icon: const Icon(Icons.admin_panel_settings_outlined,
                        size: 18),
                    label: const Text('Notification Access'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.tonalIcon(
                    key: const Key('simulate_payment_alert_btn'),
                    onPressed: () async {
                      final ev = await ref
                          .read(detectedPaymentsProvider.notifier)
                          .ingestNotificationText(
                            title: 'Google Pay',
                            body:
                                'Paid ₹450.00 to Curlies Beach Shack using HDFC Bank',
                            packageName:
                                'com.google.android.apps.nbu.paisa.user',
                          );
                      if (context.mounted && ev != null) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(
                              'Detected ${ev.appName}: ${Money.formatAmount(ev.amountPaise, currencyCode: ev.currencyCode)} to ${ev.merchant} — check Expenses tab!',
                            ),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      }
                    },
                    icon: const Icon(Icons.bolt, size: 18),
                    label: const Text('Test Alert'),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
