import 'dart:convert';
import 'dart:math';

import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/app_logger.dart';
import '../../core/sync/sync_models.dart';
import '../../core/sync/sync_plan_sync_helper.dart';
import '../../features/expenses/domain/expense_model.dart';
import '../../features/expenses/domain/recurring_expense_model.dart';
import '../local/app_database.dart';
import 'expense_repository.dart';

/// Interface for managing recurring daily expenses and idempotent occurrence generation.
abstract class RecurringExpenseRepository {
  Future<List<RecurringExpenseModel>> getRules(String tripId);
  Stream<List<RecurringExpenseModel>> watchRules(String tripId);
  Future<String> createRuleAndLogDue({
    required String tripId,
    required String description,
    required int amountPaise,
    required String category,
    required String paidBy,
    required List<ExpenseSplitModel> splits,
    required int totalDays,
    required DateTime startDate,
    String? notes,
    List<String> tags = const [],
    bool generateAllUpfront = false,
    DateTime? now,
  });
  Future<int> processDueOccurrences(String tripId, {DateTime? now});
  Future<bool> postNextOccurrenceNow(String ruleId);
  Future<void> setRuleActive(String ruleId, bool isActive);
  Future<void> deleteRule(String ruleId);
}

/// Drift SQLite implementation of [RecurringExpenseRepository].
class DriftRecurringExpenseRepository implements RecurringExpenseRepository {
  final AppDatabase _db;
  final Uuid _uuid;
  final ExpenseSyncHook? _onExpenseMutated;
  final SyncEntityMutationHook? _onRecurringMutated;

  DriftRecurringExpenseRepository(
    this._db, [
    Uuid? uuid,
    this._onExpenseMutated,
    this._onRecurringMutated,
  ]) : _uuid = uuid ?? const Uuid();

  static String encodeSplits(List<ExpenseSplitModel> splits) {
    return jsonEncode(
      splits
          .map((s) => {
                'travelerId': s.travelerId,
                'sharePaise': s.sharePaise,
              })
          .toList(),
    );
  }

  static List<ExpenseSplitModel> decodeSplits(String raw) {
    try {
      final decoded = jsonDecode(raw);
      if (decoded is List) {
        return decoded
            .whereType<Map<dynamic, dynamic>>()
            .map(
              (m) => ExpenseSplitModel(
                expenseId: '',
                travelerId: (m['travelerId'] ?? '').toString(),
                sharePaise: (m['sharePaise'] as num?)?.toInt() ?? 0,
              ),
            )
            .where((s) => s.travelerId.isNotEmpty)
            .toList();
      }
    } catch (e, st) {
      AppLogger.logError('Failed to decode recurring expense splits', e, st);
    }
    return const [];
  }

  RecurringExpenseModel _mapRow(RecurringExpense row) {
    return RecurringExpenseModel(
      id: row.id,
      tripId: row.tripId,
      description: row.description,
      amountPaise: row.amountPaise,
      category: row.category,
      paidBy: row.paidBy,
      splits: decodeSplits(row.splitsJson),
      totalDays: row.totalDays,
      generatedDaysCount: row.generatedDaysCount,
      startDate: row.startDate,
      notes: row.notes,
      tags: DriftExpenseRepository.decodeTags(row.tagsJson),
      isActive: row.isActive,
      createdAt: row.createdAt,
    );
  }

  void _notifyTripsChanged() {
    _db.notifyUpdates(
      {TableUpdate.onTable(_db.trips, kind: UpdateKind.update)},
    );
  }

  @override
  Future<List<RecurringExpenseModel>> getRules(String tripId) async {
    final rows = await (_db.select(_db.recurringExpenses)
          ..where((r) => r.tripId.equals(tripId))
          ..orderBy([(r) => OrderingTerm.desc(r.createdAt)]))
        .get();
    return rows.map(_mapRow).toList();
  }

  @override
  Stream<List<RecurringExpenseModel>> watchRules(String tripId) {
    return (_db.select(_db.recurringExpenses)
          ..where((r) => r.tripId.equals(tripId))
          ..orderBy([(r) => OrderingTerm.desc(r.createdAt)]))
        .watch()
        .map((rows) => rows.map(_mapRow).toList());
  }

  @override
  Future<String> createRuleAndLogDue({
    required String tripId,
    required String description,
    required int amountPaise,
    required String category,
    required String paidBy,
    required List<ExpenseSplitModel> splits,
    required int totalDays,
    required DateTime startDate,
    String? notes,
    List<String> tags = const [],
    bool generateAllUpfront = false,
    DateTime? now,
  }) async {
    final splitSum = splits.fold<int>(0, (s, e) => s + e.sharePaise);
    if (splitSum != amountPaise) {
      throw ArgumentError(
        'Recurring splits sum ($splitSum) must equal amount ($amountPaise)',
      );
    }

    final normalizedDays = max(1, totalDays);
    final ruleId = _uuid.v4();
    final refNow = now ?? DateTime.now();
    final trimmedNotes = notes?.trim();

    await _db.transaction(() async {
      await _db.into(_db.recurringExpenses).insert(
            RecurringExpensesCompanion.insert(
              id: ruleId,
              tripId: tripId,
              description: description.trim(),
              amountPaise: amountPaise,
              category: category,
              paidBy: paidBy,
              splitsJson: encodeSplits(splits),
              totalDays: normalizedDays,
              generatedDaysCount: const Value(0),
              startDate: startDate,
              notes: Value(
                trimmedNotes != null && trimmedNotes.isNotEmpty
                    ? trimmedNotes
                    : null,
              ),
              tagsJson: Value(DriftExpenseRepository.encodeTags(tags)),
              isActive: const Value(true),
              createdAt: refNow,
            ),
          );
    });

    if (generateAllUpfront) {
      final row = await (_db.select(_db.recurringExpenses)
            ..where((r) => r.id.equals(ruleId)))
          .getSingle();
      await _generateUpToDay(_mapRow(row), normalizedDays);
    } else {
      await processDueOccurrences(tripId, now: refNow);
    }

    _notifyTripsChanged();
    await _notifyRuleSync(ruleId);
    return ruleId;
  }

  Future<void> _notifyRuleSync(String ruleId) async {
    final hook = _onRecurringMutated;
    if (hook == null) return;
    final row = await (_db.select(_db.recurringExpenses)
          ..where((r) => r.id.equals(ruleId)))
        .getSingleOrNull();
    if (row == null) return;
    await hook(
      tripId: row.tripId,
      entityType: SyncEntityType.recurringRule,
      entityId: row.id,
      isDelete: false,
      data: SyncPlanSyncHelper.recurringRowToMap(row),
    );
  }

  @override
  Future<int> processDueOccurrences(String tripId, {DateTime? now}) async {
    final refNow = now ?? DateTime.now();
    final rules = await getRules(tripId);
    var totalCreated = 0;

    for (final rule in rules) {
      if (!rule.isActive || rule.isCompleted) continue;
      final targetDay = rule.dueDaysCount(refNow);
      if (targetDay > rule.generatedDaysCount) {
        totalCreated += await _generateUpToDay(rule, targetDay);
      }
    }

    if (totalCreated > 0) {
      _notifyTripsChanged();
    }
    return totalCreated;
  }

  @override
  Future<bool> postNextOccurrenceNow(String ruleId) async {
    final row = await (_db.select(_db.recurringExpenses)
          ..where((r) => r.id.equals(ruleId)))
        .getSingleOrNull();
    if (row == null) return false;
    final rule = _mapRow(row);
    if (rule.isCompleted) return false;
    final count = await _generateUpToDay(rule, rule.generatedDaysCount + 1);
    if (count > 0) {
      _notifyTripsChanged();
      return true;
    }
    return false;
  }

  Future<int> _generateUpToDay(
    RecurringExpenseModel rule,
    int targetDayCount,
  ) async {
    final cappedTarget = min(targetDayCount, rule.totalDays);
    if (cappedTarget <= rule.generatedDaysCount) return 0;

    var created = 0;
    final createdPayloads = <({String id, Map<String, dynamic> data})>[];
    await _db.transaction(() async {
      for (int day = rule.generatedDaysCount + 1; day <= cappedTarget; day++) {
        final marker = 'recurring:${rule.id}:day$day';
        // Idempotent guard so the same day occurrence is never double-posted
        final existing = await (_db.select(_db.expenses)
              ..where(
                (e) => e.tripId.equals(rule.tripId) & e.upiTxnId.equals(marker),
              ))
            .getSingleOrNull();
        if (existing != null) continue;

        final expenseId = _uuid.v4();
        final occurrenceDate = rule.startDate.add(Duration(days: day - 1));
        final desc = rule.totalDays > 1
            ? '${rule.description} (Day $day/${rule.totalDays})'
            : rule.description;
        final combinedTags = DriftExpenseRepository.normalizeTags([
          ...rule.tags,
          'recurring',
        ]);

        await _db.into(_db.expenses).insert(
              ExpensesCompanion.insert(
                id: expenseId,
                tripId: rule.tripId,
                description: desc,
                amountPaise: rule.amountPaise,
                category: rule.category,
                paidBy: rule.paidBy,
                source: const Value('recurring'),
                upiTxnId: Value(marker),
                confirmed: const Value(true),
                createdAt: occurrenceDate,
                notes: Value(rule.notes),
                tagsJson: Value(DriftExpenseRepository.encodeTags(combinedTags)),
              ),
            );

        for (final split in rule.splits) {
          await _db.into(_db.expenseSplits).insert(
                ExpenseSplitsCompanion.insert(
                  expenseId: expenseId,
                  travelerId: split.travelerId,
                  sharePaise: split.sharePaise,
                ),
              );
        }
        createdPayloads.add((
          id: expenseId,
          data: {
            'description': desc,
            'amountPaise': rule.amountPaise,
            'category': rule.category,
            'paidBy': rule.paidBy,
            'source': 'recurring',
            'confirmed': true,
            'upiTxnId': marker,
            if (rule.notes != null) 'notes': rule.notes,
            'tags': combinedTags,
            'createdAt': occurrenceDate.toUtc().toIso8601String(),
            'splits': rule.splits
                .map((s) => {
                      'travelerId': s.travelerId,
                      'sharePaise': s.sharePaise,
                    })
                .toList(),
          },
        ));
        created++;
      }

      await (_db.update(_db.recurringExpenses)
            ..where((r) => r.id.equals(rule.id)))
          .write(
        RecurringExpensesCompanion(
          generatedDaysCount: Value(cappedTarget),
        ),
      );
    });

    for (final item in createdPayloads) {
      await _onExpenseMutated?.call(
        tripId: rule.tripId,
        expenseId: item.id,
        isDelete: false,
        data: item.data,
      );
    }

    if (created > 0) {
      await _notifyRuleSync(rule.id);
    }

    return created;
  }

  @override
  Future<void> setRuleActive(String ruleId, bool isActive) async {
    await (_db.update(_db.recurringExpenses)..where((r) => r.id.equals(ruleId)))
        .write(RecurringExpensesCompanion(isActive: Value(isActive)));
    await _notifyRuleSync(ruleId);
  }

  @override
  Future<void> deleteRule(String ruleId) async {
    final existing = _onRecurringMutated != null
        ? await (_db.select(_db.recurringExpenses)
              ..where((r) => r.id.equals(ruleId)))
            .getSingleOrNull()
        : null;
    await (_db.delete(_db.recurringExpenses)..where((r) => r.id.equals(ruleId)))
        .go();
    _notifyTripsChanged();
    if (existing != null) {
      await _onRecurringMutated?.call(
        tripId: existing.tripId,
        entityType: SyncEntityType.recurringRule,
        entityId: ruleId,
        isDelete: true,
      );
    }
  }
}
