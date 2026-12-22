import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

import '../../../../core/constants/categories.dart';
import '../../../../core/labs_provider.dart';
import '../../../../core/money.dart';
import '../../../../core/services/payment_listener_provider.dart';
import '../../../../core/services/payment_notification_parser.dart';
import '../../../../core/sync/sync_models.dart';
import '../../../../core/sync/sync_providers.dart';
import '../../../../core/widgets/responsive_center.dart';
import '../../../../data/providers.dart';
import '../../../sync/presentation/widgets/cloud_sync_sheet.dart';
import '../../../trips/domain/trip_model.dart';
import '../../domain/expense_filter.dart';
import '../../domain/expense_model.dart';
import '../../../../core/widgets/motion.dart';
import '../widgets/quick_add_expense_sheet.dart';
import '../widgets/expense_comments_sheet.dart';
import '../widgets/receipt_preview_dialog.dart';
import '../widgets/recurring_rules_sheet.dart';

/// Screen listing all trip expenses with search, sort, and category/payer filters.
class ExpenseListScreen extends ConsumerStatefulWidget {
  final TripWithDetails trip;

  const ExpenseListScreen({
    super.key,
    required this.trip,
  });

  @override
  ConsumerState<ExpenseListScreen> createState() => _ExpenseListScreenState();
}

class _ExpenseListScreenState extends ConsumerState<ExpenseListScreen> {
  final TextEditingController _searchController = TextEditingController();
  bool _isSearching = false;
  bool _syncedDueRecurring = false;
  ExpenseFilterCriteria _criteria = const ExpenseFilterCriteria();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _syncedDueRecurring) return;
      _syncedDueRecurring = true;
      if (widget.trip.recurringCount > 0) {
        ref
            .read(recurringExpenseRepositoryProvider)
            .processDueOccurrences(widget.trip.id);
      }
    });
  }

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Color _categoryColor(String key) {
    switch (key.toLowerCase()) {
      case 'stay':
        return Colors.blue.shade600;
      case 'food':
        return Colors.orange.shade600;
      case 'transport':
        return Colors.green.shade600;
      case 'activities':
        return Colors.purple.shade600;
      case 'shopping':
        return Colors.pink.shade500;
      case 'buffer':
      default:
        return Colors.teal.shade600;
    }
  }

  Future<void> _deleteExpense(ExpenseWithSplits expense) async {
    if (widget.trip.isLocked) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Trip is locked — unlock it from Settle up first.'),
        ),
      );
      return;
    }
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Delete expense?'),
        content: Text('Are you sure you want to delete "${expense.description}"?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.of(ctx).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );

    if (confirmed == true) {
      await ref.read(expenseRepositoryProvider).deleteExpense(expense.id);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Deleted "${expense.description}"')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final expensesAsync = ref.watch(tripExpensesProvider(widget.trip.id));
    final labsEnabled = ref.watch(labsEnabledProvider);
    final detectedPayments = labsEnabled
        ? ref.watch(detectedPaymentsProvider)
        : const <DetectedPaymentEvent>[];
    final syncRoom = ref.watch(tripSyncRoomProvider(widget.trip.id)).value;
    final cloudConfig = ref.watch(cloudBackendConfigProvider);
    final wifiServer = ref.watch(localShareServerProvider);
    final theme = Theme.of(context);
    final travelersMap = {
      for (final t in widget.trip.travelers) t.id: t.name,
    };

    return Scaffold(
      appBar: AppBar(
        title: _isSearching
            ? TextField(
                key: const Key('expense_search_field'),
                controller: _searchController,
                autofocus: true,
                decoration: InputDecoration(
                  hintText: 'Search description, #tags, notes...',
                  border: InputBorder.none,
                  hintStyle: TextStyle(color: Colors.grey.shade400),
                ),
                onChanged: (val) {
                  setState(() {
                    _criteria = _criteria.copyWith(searchQuery: val);
                  });
                },
              )
            : const Text('Expenses'),
        actions: [
          if (_isSearching)
            IconButton(
              key: const Key('clear_search_btn'),
              icon: const Icon(Icons.close),
              tooltip: 'Close search',
              onPressed: () {
                setState(() {
                  _searchController.clear();
                  _criteria = _criteria.copyWith(searchQuery: '');
                  _isSearching = false;
                });
              },
            )
          else ...[
            IconButton(
              key: const Key('open_search_btn'),
              icon: const Icon(Icons.search),
              tooltip: 'Search expenses',
              onPressed: () => setState(() => _isSearching = true),
            ),
            if (syncRoom != null)
              IconButton(
                key: const Key('sync_expenses_now_btn'),
                icon: syncRoom.status == SyncStatus.syncing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.sync_rounded),
                tooltip: 'Sync shared expenses',
                onPressed: syncRoom.status == SyncStatus.syncing
                    ? null
                    : () async {
                        final report = await ref
                            .read(syncEngineProvider)
                            .syncTrip(widget.trip.id);
                        if (!context.mounted) return;
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            content: Text(report.message),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                      },
              ),
            IconButton(
              key: const Key('open_recurring_sheet_btn'),
              icon: Badge.count(
                count: widget.trip.recurringCount,
                isLabelVisible: widget.trip.recurringCount > 0,
                child: const Icon(Icons.repeat_rounded),
              ),
              tooltip: 'Recurring daily expenses',
              onPressed: () =>
                  RecurringRulesSheet.show(context, trip: widget.trip),
            ),
            PopupMenuButton<ExpenseSortOption>(
              key: const Key('sort_expenses_menu_btn'),
              icon: const Icon(Icons.sort),
              tooltip: 'Sort by',
              initialValue: _criteria.sortOption,
              onSelected: (option) {
                setState(() {
                  _criteria = _criteria.copyWith(sortOption: option);
                });
              },
              itemBuilder: (context) => ExpenseSortOption.values.map((option) {
                final isSelected = option == _criteria.sortOption;
                return PopupMenuItem(
                  value: option,
                  child: Row(
                    children: [
                      if (isSelected)
                        Icon(Icons.check, size: 18, color: theme.colorScheme.primary)
                      else
                        const SizedBox(width: 18),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          option.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                    ],
                  ),
                );
              }).toList(),
            ),
          ],
        ],
      ),
      floatingActionButton: widget.trip.isLocked
          ? null
          : Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                FadeSlideIn(
                  delay: Motion.medium,
                  offset: const Offset(0, 0.4),
                  child: FloatingActionButton.small(
                    key: const Key('quick_add_fab'),
                    heroTag: 'quick_add_fab',
                    tooltip: 'Quick add in one sentence',
                    onPressed: () =>
                        QuickAddExpenseSheet.show(context, widget.trip),
                    child: const Icon(Icons.auto_awesome_rounded),
                  ),
                ),
                const SizedBox(height: 12),
                FloatingActionButton.extended(
                  key: const Key('add_expense_fab'),
                  heroTag: 'add_expense_fab',
                  onPressed: () =>
                      context.push('/trips/${widget.trip.id}/expenses/new'),
                  icon: const Icon(Icons.add),
                  label: const Text('Add expense'),
                ),
              ],
            ),
      body: ResponsiveCenter(
        child: Column(
          children: [
            // Filter & Sort Chips Row
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
              child: Row(
                children: [
                  // Active Sort chip (shown if not default)
                  if (_criteria.sortOption != ExpenseSortOption.dateDesc) ...[
                    InputChip(
                      avatar: const Icon(Icons.sort, size: 16),
                      label: Text(_criteria.sortOption.label),
                      selected: true,
                      onDeleted: () {
                        setState(() {
                          _criteria = _criteria.copyWith(
                            sortOption: ExpenseSortOption.dateDesc,
                          );
                        });
                      },
                    ),
                    const SizedBox(width: 8),
                  ],

                  // Category Filter
                  FilterChip(
                    label: Text('Category: ${_criteria.category}'),
                    selected: _criteria.category != 'All',
                    onSelected: (_) {
                      _showCategoryFilterSheet();
                    },
                  ),
                  const SizedBox(width: 8),

                  // Payer Filter
                  FilterChip(
                    label: Text(
                      _criteria.paidByTravelerId == 'All'
                          ? 'Paid by: All'
                          : 'Paid by: ${travelersMap[_criteria.paidByTravelerId] ?? "Traveler"}',
                    ),
                    selected: _criteria.paidByTravelerId != 'All',
                    onSelected: (_) {
                      _showPayerFilterSheet(travelersMap);
                    },
                  ),
                  const SizedBox(width: 8),

                  // Ownership Filter (All / Group / Personal)
                  FilterChip(
                    key: const Key('ownership_filter_chip'),
                    label: Text(
                      switch (_criteria.ownership) {
                        'group' => 'Split: Group only',
                        'personal' => 'Split: Personal',
                        _ => 'Split: All',
                      },
                    ),
                    selected: _criteria.ownership != 'all',
                    onSelected: (_) {
                      final next = switch (_criteria.ownership) {
                        'all' => 'group',
                        'group' => 'personal',
                        _ => 'all',
                      };
                      setState(() {
                        _criteria = _criteria.copyWith(ownership: next);
                      });
                    },
                  ),
                  const SizedBox(width: 8),

                  // Tag Filter
                  FilterChip(
                    key: const Key('tag_filter_chip'),
                    label: Text(
                      _criteria.tag == 'All'
                          ? 'Tag: All'
                          : 'Tag: #${_criteria.tag}',
                    ),
                    selected: _criteria.tag != 'All',
                    onSelected: (_) {
                      final allTags = <String>{
                        for (final e
                            in expensesAsync.asData?.value ??
                                const <ExpenseWithSplits>[])
                          ...e.tags,
                      }.toList()
                        ..sort();
                      _showTagFilterSheet(allTags);
                    },
                  ),

                  // Active Search Query chip (shown when search bar is closed)
                  if (!_isSearching && _criteria.searchQuery.trim().isNotEmpty) ...[
                    const SizedBox(width: 8),
                    InputChip(
                      avatar: const Icon(Icons.search, size: 16),
                      label: Text('"${_criteria.searchQuery.trim()}"'),
                      onDeleted: () {
                        setState(() {
                          _searchController.clear();
                          _criteria = _criteria.copyWith(searchQuery: '');
                        });
                      },
                    ),
                  ],

                  if (_criteria.hasActiveFilters) ...[
                    const SizedBox(width: 8),
                    ActionChip(
                      label: const Text('Reset filters'),
                      onPressed: () {
                        setState(() {
                          _searchController.clear();
                          _criteria = const ExpenseFilterCriteria();
                          _isSearching = false;
                        });
                      },
                    ),
                  ],
                ],
              ),
            ),
            const Divider(height: 1),

            if (syncRoom != null)
              _buildExpenseSyncBanner(
                context,
                room: syncRoom,
                hasCloudBackend: cloudConfig.isConfigured,
                isWifiHostActive: wifiServer.isRunning &&
                    wifiServer.activeTripId == widget.trip.id,
              ),

            if (labsEnabled && detectedPayments.isNotEmpty)
              Container(
                key: const Key('detected_payment_banner'),
                margin: const EdgeInsets.fromLTRB(16, 10, 16, 2),
                padding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                decoration: BoxDecoration(
                  color: theme.colorScheme.secondaryContainer.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.payments_outlined,
                      size: 20,
                      color: theme.colorScheme.onSecondaryContainer,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${detectedPayments.first.appName} detected • ${Money.formatAmount(detectedPayments.first.amountPaise, currencyCode: detectedPayments.first.currencyCode)}',
                            style: theme.textTheme.labelLarge?.copyWith(
                              fontWeight: FontWeight.bold,
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                          ),
                          Text(
                            'Paid to ${detectedPayments.first.merchant} • Tap Log to add',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: theme.colorScheme.onSecondaryContainer,
                            ),
                          ),
                        ],
                      ),
                    ),
                    TextButton(
                      key: const Key('log_detected_payment_btn'),
                      onPressed: () {
                        final ev = detectedPayments.first;
                        ref.read(detectedPaymentsProvider.notifier).dismiss(ev.id);
                        final uri = Uri(
                          path: '/trips/${widget.trip.id}/expenses/new',
                          queryParameters: {
                            'desc': ev.merchant,
                            'amt': Money.paiseToDecimalString(ev.amountPaise),
                            'cat': ev.suggestedCategory,
                            'notes': 'Auto-detected from ${ev.appName}',
                          },
                        );
                        context.push(uri.toString());
                      },
                      child: const Text('Log'),
                    ),
                    IconButton(
                      key: const Key('dismiss_detected_payment_btn'),
                      visualDensity: VisualDensity.compact,
                      icon: const Icon(Icons.close, size: 18),
                      onPressed: () => ref
                          .read(detectedPaymentsProvider.notifier)
                          .dismiss(detectedPayments.first.id),
                    ),
                  ],
                ),
              ),

            if (widget.trip.recurringCount > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: InkWell(
                  key: const Key('manage_recurring_btn'),
                  borderRadius: BorderRadius.circular(10),
                  onTap: () =>
                      RecurringRulesSheet.show(context, trip: widget.trip),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer.withValues(alpha: 0.4),
                      borderRadius: BorderRadius.circular(10),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.repeat_rounded,
                          size: 16,
                          color: theme.colorScheme.primary,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            '${widget.trip.recurringCount} recurring daily rule(s) active • Tap to manage',
                            style: theme.textTheme.bodySmall?.copyWith(
                              fontWeight: FontWeight.w600,
                              color: theme.colorScheme.primary,
                            ),
                          ),
                        ),
                        const Icon(Icons.chevron_right, size: 18),
                      ],
                    ),
                  ),
                ),
              ),

            // Expenses List
            Expanded(
              child: expensesAsync.when(
                loading: () => const Center(child: CircularProgressIndicator()),
                error: (err, _) => Center(child: Text('Error: $err')),
                data: (expenses) {
                  // Apply search, filters and sorting
                  final filtered = _criteria.apply(expenses);

                  if (filtered.isEmpty) {
                    return Center(
                      child: Padding(
                        padding: const EdgeInsets.all(32),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.receipt_outlined,
                              size: 48,
                              color: Colors.grey.shade400,
                            ),
                            const SizedBox(height: 12),
                            Text(
                              expenses.isEmpty
                                  ? 'No expenses recorded yet'
                                  : 'No matching expenses found',
                              style: theme.textTheme.titleMedium,
                            ),
                            const SizedBox(height: 4),
                            Text(
                              expenses.isEmpty
                                  ? 'Tap "+ Add expense" below to log the first one.'
                                  : 'Try adjusting your search query or filters.',
                              textAlign: TextAlign.center,
                              style: TextStyle(color: Colors.grey.shade600),
                            ),
                            if (_criteria.hasActiveFilters) ...[
                              const SizedBox(height: 16),
                              OutlinedButton.icon(
                                icon: const Icon(Icons.filter_alt_off),
                                label: const Text('Reset search & filters'),
                                onPressed: () {
                                  setState(() {
                                    _searchController.clear();
                                    _criteria = const ExpenseFilterCriteria();
                                    _isSearching = false;
                                  });
                                },
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  }

                return ListView.separated(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 88),
                  itemCount: filtered.length,
                  separatorBuilder: (context, index) =>
                      const SizedBox(height: 10),
                  itemBuilder: staggered((context, index) {
                    final exp = filtered[index];
                    final payerName = travelersMap[exp.paidBy] ?? 'Unknown';
                    final color = _categoryColor(exp.category);
                    final hasReceiptPhoto = exp.receiptImagePath != null &&
                        exp.receiptImagePath!.isNotEmpty &&
                        File(exp.receiptImagePath!).existsSync();

                    return Dismissible(
                      key: Key('expense_${exp.id}'),
                      direction: DismissDirection.endToStart,
                      background: Container(
                        alignment: Alignment.centerRight,
                        padding: const EdgeInsets.only(right: 20),
                        decoration: BoxDecoration(
                          color: theme.colorScheme.error,
                          borderRadius: BorderRadius.circular(12),
                        ),
                        child: const Icon(
                          Icons.delete_outline,
                          color: Colors.white,
                        ),
                      ),
                      confirmDismiss: (_) async {
                        await _deleteExpense(exp);
                        return false;
                      },
                      child: Card(
                        clipBehavior: Clip.antiAlias,
                        child: InkWell(
                          onTap: () => context.push(
                            '/trips/${widget.trip.id}/expenses/${exp.id}/edit',
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(14),
                            child: Row(
                              children: [
                                // Category color bar
                                Container(
                                  width: 4,
                                  height: 48,
                                  decoration: BoxDecoration(
                                    color: color,
                                    borderRadius: BorderRadius.circular(2),
                                  ),
                                ),
                                const SizedBox(width: 12),

                                if (hasReceiptPhoto) ...[
                                  InkWell(
                                    key: Key('receipt_thumb_${exp.id}'),
                                    borderRadius: BorderRadius.circular(8),
                                    onTap: () => ReceiptPreviewDialog.show(
                                      context,
                                      imagePath: exp.receiptImagePath!,
                                      title: exp.description,
                                      subtitle:
                                          '${Money.formatAmount(exp.amountPaise, currencyCode: widget.trip.currency)} • ${exp.category}',
                                    ),
                                    child: Stack(
                                      children: [
                                        ClipRRect(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          child: Image.file(
                                            File(exp.receiptImagePath!),
                                            width: 44,
                                            height: 44,
                                            fit: BoxFit.cover,
                                          ),
                                        ),
                                        Positioned(
                                          right: 2,
                                          bottom: 2,
                                          child: Container(
                                            padding: const EdgeInsets.all(2),
                                            decoration: BoxDecoration(
                                              color: Colors.black
                                                  .withValues(alpha: 0.65),
                                              borderRadius:
                                                  BorderRadius.circular(4),
                                            ),
                                            child: const Icon(
                                              Icons.receipt_long,
                                              size: 11,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                ],

                                // Details
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        exp.description,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.bold,
                                          fontSize: 15,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Row(
                                        children: [
                                          if (exp.source == 'settlement') ...[
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              margin: const EdgeInsets.only(right: 6),
                                              decoration: BoxDecoration(
                                                color: const Color(0xFF10B981)
                                                    .withValues(alpha: 0.15),
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                              child: const Text(
                                                'Settlement',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                  color: Color(0xFF10B981),
                                                ),
                                              ),
                                            ),
                                          ] else if (exp.isPersonal) ...[
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              margin: const EdgeInsets.only(right: 6),
                                              decoration: BoxDecoration(
                                                color: Theme.of(context)
                                                    .colorScheme
                                                    .tertiaryContainer,
                                                borderRadius: BorderRadius.circular(4),
                                              ),
                                              child: Text(
                                                'Personal',
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.bold,
                                                  color: Theme.of(context)
                                                      .colorScheme
                                                      .onTertiaryContainer,
                                                ),
                                              ),
                                            ),
                                          ],
                                          Expanded(
                                            child: Text.rich(
                                              TextSpan(
                                                children: [
                                                  TextSpan(
                                                    text: DateFormat('dd MMM').format(exp.createdAt),
                                                    style: TextStyle(color: Colors.grey.shade600),
                                                  ),
                                                  const TextSpan(text: ' • '),
                                                  TextSpan(
                                                    text: exp.category,
                                                    style: TextStyle(
                                                      fontWeight: FontWeight.w500,
                                                      color: color,
                                                    ),
                                                  ),
                                                  const TextSpan(text: ' • '),
                                                  TextSpan(
                                                    text: 'Paid by $payerName',
                                                    style: TextStyle(color: Colors.grey.shade600),
                                                  ),
                                                ],
                                              ),
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(fontSize: 12),
                                            ),
                                          ),
                                        ],
                                      ),
                                      if (exp.notes != null &&
                                          exp.notes!.trim().isNotEmpty) ...[
                                        const SizedBox(height: 4),
                                        Text(
                                          exp.notes!.trim(),
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                            fontSize: 11,
                                            fontStyle: FontStyle.italic,
                                            color: Colors.grey.shade600,
                                          ),
                                        ),
                                      ],
                                      const SizedBox(height: 5),
                                      Wrap(
                                        spacing: 5,
                                        runSpacing: 4,
                                        crossAxisAlignment:
                                            WrapCrossAlignment.center,
                                        children: [
                                          if (exp.originalCurrency != null &&
                                              exp.originalAmountPaise != null)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: theme.colorScheme
                                                    .secondaryContainer,
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                Money.formatAmount(
                                                  exp.originalAmountPaise!,
                                                  currencyCode:
                                                      exp.originalCurrency!,
                                                ),
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  fontWeight: FontWeight.w600,
                                                  color: theme.colorScheme
                                                      .onSecondaryContainer,
                                                ),
                                              ),
                                            ),
                                          ...exp.tags.take(3).map(
                                                (tag) => Container(
                                                  padding: const EdgeInsets
                                                      .symmetric(
                                                    horizontal: 6,
                                                    vertical: 2,
                                                  ),
                                                  decoration: BoxDecoration(
                                                    color: theme.colorScheme
                                                        .surfaceContainerHighest,
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                      6,
                                                    ),
                                                  ),
                                                  child: Text(
                                                    '#$tag',
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      color: theme.colorScheme
                                                          .onSurfaceVariant,
                                                    ),
                                                  ),
                                                ),
                                              ),
                                          InkWell(
                                            key: Key(
                                              'expense_comments_btn_${exp.id}',
                                            ),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            onTap: () =>
                                                ExpenseCommentsSheet.show(
                                              context,
                                              trip: widget.trip,
                                              expense: exp,
                                            ),
                                            child: Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 6,
                                                vertical: 2,
                                              ),
                                              decoration: BoxDecoration(
                                                color: exp.openDisputeCount > 0
                                                    ? theme.colorScheme
                                                        .errorContainer
                                                    : theme.colorScheme
                                                        .primaryContainer
                                                        .withValues(
                                                        alpha: 0.4,
                                                      ),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Row(
                                                mainAxisSize: MainAxisSize.min,
                                                children: [
                                                  Icon(
                                                    exp.openDisputeCount > 0
                                                        ? Icons.flag
                                                        : Icons
                                                            .chat_bubble_outline,
                                                    size: 11,
                                                    color:
                                                        exp.openDisputeCount > 0
                                                            ? theme.colorScheme
                                                                .error
                                                            : theme.colorScheme
                                                                .primary,
                                                  ),
                                                  const SizedBox(width: 3),
                                                  Text(
                                                    exp.openDisputeCount > 0
                                                        ? '${exp.openDisputeCount} dispute'
                                                        : (exp.commentCount > 0
                                                            ? '${exp.commentCount}'
                                                            : 'Comment'),
                                                    style: TextStyle(
                                                      fontSize: 10,
                                                      fontWeight:
                                                          FontWeight.w600,
                                                      color:
                                                          exp.openDisputeCount >
                                                                  0
                                                              ? theme
                                                                  .colorScheme
                                                                  .error
                                                              : theme
                                                                  .colorScheme
                                                                  .primary,
                                                    ),
                                                  ),
                                                ],
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 8),

                                // Amount & Split info
                                Column(
                                  mainAxisSize: MainAxisSize.min,
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      Money.formatAmount(
                                        exp.amountPaise,
                                        currencyCode: widget.trip.currency,
                                      ),
                                      style: const TextStyle(
                                        fontWeight: FontWeight.bold,
                                        fontSize: 15,
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      '${exp.splits.length} split',
                                      style: TextStyle(
                                        fontSize: 11,
                                        color: Colors.grey.shade500,
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    );
                  }),
                );
              },
            ),
          ),
        ],
      ),
    ),
  );
  }

  Widget _buildExpenseSyncBanner(
    BuildContext context, {
    required TripSyncRoom room,
    required bool hasCloudBackend,
    required bool isWifiHostActive,
  }) {
    final isWifiLive = room.hasLanPeer || isWifiHostActive;
    final hasAnyLiveSync = hasCloudBackend || isWifiLive;
    final theme = Theme.of(context);

    final Color bgColor;
    final Color fgColor;
    final IconData icon;
    final String label;

    if (!hasAnyLiveSync) {
      bgColor = Colors.amber.shade50;
      fgColor = Colors.amber.shade900;
      icon = Icons.portable_wifi_off_rounded;
      label =
          'Joined locally (${room.inviteCode}) • Tap to enable Wi-Fi or Cloud live expense sync';
    } else if (hasCloudBackend) {
      bgColor = Colors.green.shade50;
      fgColor = Colors.green.shade800;
      icon = Icons.cloud_done_outlined;
      label =
          'Live Cloud Sync active (${room.inviteCode}) • Auto-syncing expenses';
    } else {
      bgColor = Colors.teal.shade50;
      fgColor = Colors.teal.shade800;
      icon = Icons.wifi_tethering;
      label =
          'Live Wi-Fi Sync active (${room.inviteCode}) • Auto-syncing expenses';
    }

    return Material(
      color: bgColor,
      child: InkWell(
        onTap: () => showModalBottomSheet<void>(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => CloudSyncSheet(trip: widget.trip),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
          child: Row(
            children: [
              Icon(icon, size: 16, color: fgColor),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  label,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: fgColor,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              Icon(Icons.chevron_right, size: 16, color: fgColor),
            ],
          ),
        ),
      ),
    );
  }

  void _showCategoryFilterSheet() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('All categories'),
                selected: _criteria.category == 'All',
                onTap: () {
                  setState(() {
                    _criteria = _criteria.copyWith(category: 'All');
                  });
                  Navigator.of(ctx).pop();
                },
              ),
              ...TripCategory.all.map((c) => ListTile(
                    title: Text(c.displayName),
                    selected: _criteria.category == c.key,
                    onTap: () {
                      setState(() {
                        _criteria = _criteria.copyWith(category: c.key);
                      });
                      Navigator.of(ctx).pop();
                    },
                  )),
            ],
          ),
        ),
      ),
    );
  }

  void _showPayerFilterSheet(Map<String, String> travelersMap) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('All payers'),
                selected: _criteria.paidByTravelerId == 'All',
                onTap: () {
                  setState(() {
                    _criteria = _criteria.copyWith(paidByTravelerId: 'All');
                  });
                  Navigator.of(ctx).pop();
                },
              ),
              ...widget.trip.travelers.map((t) => ListTile(
                    title: Text(t.name),
                    selected: _criteria.paidByTravelerId == t.id,
                    onTap: () {
                      setState(() {
                        _criteria = _criteria.copyWith(paidByTravelerId: t.id);
                      });
                      Navigator.of(ctx).pop();
                    },
                  )),
            ],
          ),
        ),
      ),
    );
  }

  void _showTagFilterSheet(List<String> availableTags) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (ctx) => SafeArea(
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              ListTile(
                title: const Text('All tags'),
                selected: _criteria.tag == 'All',
                onTap: () {
                  setState(() {
                    _criteria = _criteria.copyWith(tag: 'All');
                  });
                  Navigator.of(ctx).pop();
                },
              ),
              if (availableTags.isEmpty)
                const Padding(
                  padding: EdgeInsets.all(16),
                  child: Text('No tags logged in this trip yet.'),
                )
              else
                ...availableTags.map(
                  (tag) => ListTile(
                    leading: const Icon(Icons.tag, size: 18),
                    title: Text('#$tag'),
                    selected: _criteria.tag.toLowerCase() == tag.toLowerCase(),
                    onTap: () {
                      setState(() {
                        _criteria = _criteria.copyWith(tag: tag);
                      });
                      Navigator.of(ctx).pop();
                    },
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}
