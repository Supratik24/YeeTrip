import 'package:flutter/material.dart';
import '../../../../core/widgets/motion.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../../../core/labs_provider.dart';
import '../../../../core/widgets/responsive_center.dart';
import '../../../../data/providers.dart';
import '../../../../l10n/app_localizations.dart';
import '../../../trips/domain/trip_model.dart';
import '../../services/pdf_report_service.dart';
import '../../services/settings_backup_service.dart';
import '../widgets/settings_account_card.dart';
import '../widgets/settings_device_cards.dart';
import '../widgets/settings_export_and_about_cards.dart';
import '../widgets/settings_labs_card.dart';
import '../widgets/settings_preferences_cards.dart';
import '../widgets/settings_scheduled_backup_card.dart';
import '../widgets/settings_trip_and_sync_cards.dart';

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
  bool _isBackingUp = false;

  Future<void> _handleExport() async {
    final expenses =
        ref.read(tripExpensesProvider(widget.trip.id)).value ?? [];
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
      await SettingsBackupService.exportCsv(
        context,
        trip: widget.trip,
        expenses: expenses,
      );
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _handleExportPdf() async {
    final expenses =
        ref.read(tripExpensesProvider(widget.trip.id)).value ?? [];
    setState(() => _isExporting = true);
    try {
      await PdfReportService.exportAndShare(
        trip: widget.trip,
        expenses: expenses,
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text('Failed to create PDF: $e'),
            behavior: SnackBarBehavior.floating,
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _isExporting = false);
    }
  }

  Future<void> _handleBackupJson() async {
    final expenses =
        ref.read(tripExpensesProvider(widget.trip.id)).value ?? [];
    setState(() => _isBackingUp = true);
    try {
      await SettingsBackupService.backupJson(
        context,
        ref,
        trip: widget.trip,
        expenses: expenses,
      );
    } finally {
      if (mounted) setState(() => _isBackingUp = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = AppLocalizations.of(context);
    final expensesAsync = ref.watch(tripExpensesProvider(widget.trip.id));
    final expenses = expensesAsync.value ?? const [];
    final labsEnabled = ref.watch(labsEnabledProvider);

    return Scaffold(
      appBar: AppBar(
        title: Text(l10n?.settingsTab ?? 'Settings'),
      ),
      body: ResponsiveCenter(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: staggerChildren([
            const SettingsAccountCard(),
            const SizedBox(height: 16),
            SettingsTripSummaryCard(
              trip: widget.trip,
              expenseCount: expenses.length,
            ),
            const SizedBox(height: 16),
            SettingsCloudSyncCard(trip: widget.trip),
            const SizedBox(height: 16),
            SettingsNotificationsCard(trip: widget.trip),
            const SizedBox(height: 16),
            const SettingsLanguageCard(),
            const SizedBox(height: 16),
            const SettingsAppearanceCard(),
            const SizedBox(height: 16),
            SettingsDataExportCard(
              trip: widget.trip,
              expenses: expenses,
              isExporting: _isExporting,
              isBackingUp: _isBackingUp,
              onExportCsv: _handleExport,
              onExportPdf: _handleExportPdf,
              onBackupJson: _handleBackupJson,
              onRestoreJson: () =>
                  SettingsBackupService.showRestoreJsonDialog(context, ref),
            ),
            const SizedBox(height: 16),
            const SettingsAboutCard(),
            const SizedBox(height: 16),
            SettingsScheduledBackupCard(trip: widget.trip),
            const SizedBox(height: 16),
            SettingsHomeWidgetCard(trip: widget.trip),
            const SizedBox(height: 16),
            const SettingsLabsCard(),
            if (labsEnabled) ...[
              const SizedBox(height: 16),
              const SettingsPaymentAutoLogCard(),
            ],
          ]),
        ),
      ),
    );
  }
}
