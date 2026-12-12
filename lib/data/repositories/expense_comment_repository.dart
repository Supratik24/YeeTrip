import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../core/sync/sync_models.dart';
import '../../core/sync/sync_plan_sync_helper.dart';
import '../../features/expenses/domain/expense_comment_model.dart';
import '../local/app_database.dart';

/// Clean interface for per-expense group comments and dispute tracking.
abstract class ExpenseCommentRepository {
  Future<List<ExpenseCommentModel>> getCommentsForExpense(String expenseId);
  Stream<List<ExpenseCommentModel>> watchCommentsForExpense(String expenseId);
  Future<String> addComment({
    required String expenseId,
    required String tripId,
    String? authorTravelerId,
    required String authorName,
    required String body,
    bool isDispute = false,
  });
  Future<void> setDisputeResolved(String commentId, bool resolved);
  Future<void> deleteComment(String commentId);
}

/// Drift implementation of [ExpenseCommentRepository].
class DriftExpenseCommentRepository implements ExpenseCommentRepository {
  final AppDatabase _db;
  final Uuid _uuid;
  final SyncEntityMutationHook? _onCommentMutated;

  DriftExpenseCommentRepository(
    this._db, [
    Uuid? uuid,
    this._onCommentMutated,
  ]) : _uuid = uuid ?? const Uuid();

  void _notifyExpensesUpdated() {
    _db.notifyUpdates(
      {TableUpdate.onTable(_db.expenses, kind: UpdateKind.update)},
    );
  }

  @override
  Future<List<ExpenseCommentModel>> getCommentsForExpense(
    String expenseId,
  ) async {
    final rows = await (_db.select(_db.expenseComments)
          ..where((c) => c.expenseId.equals(expenseId))
          ..orderBy([(c) => OrderingTerm.asc(c.createdAt)]))
        .get();
    return rows.map(_mapRow).toList();
  }

  @override
  Stream<List<ExpenseCommentModel>> watchCommentsForExpense(
    String expenseId,
  ) {
    return (_db.select(_db.expenseComments)
          ..where((c) => c.expenseId.equals(expenseId))
          ..orderBy([(c) => OrderingTerm.asc(c.createdAt)]))
        .watch()
        .map((rows) => rows.map(_mapRow).toList());
  }

  @override
  Future<String> addComment({
    required String expenseId,
    required String tripId,
    String? authorTravelerId,
    required String authorName,
    required String body,
    bool isDispute = false,
  }) async {
    final cleanBody = body.trim();
    if (cleanBody.isEmpty) {
      throw ArgumentError('Comment cannot be empty');
    }

    final id = _uuid.v4();
    await _db.into(_db.expenseComments).insert(
          ExpenseCommentsCompanion.insert(
            id: id,
            expenseId: expenseId,
            tripId: tripId,
            authorTravelerId: Value(authorTravelerId),
            authorName: authorName.trim().isNotEmpty ? authorName.trim() : 'Traveler',
            body: cleanBody,
            isDispute: Value(isDispute),
            isResolved: const Value(false),
            createdAt: DateTime.now(),
          ),
        );
    _notifyExpensesUpdated();
    await _notifySync(id);
    return id;
  }

  Future<void> _notifySync(String commentId) async {
    final hook = _onCommentMutated;
    if (hook == null) return;
    final row = await (_db.select(_db.expenseComments)
          ..where((c) => c.id.equals(commentId)))
        .getSingleOrNull();
    if (row == null) return;
    await hook(
      tripId: row.tripId,
      entityType: SyncEntityType.expenseComment,
      entityId: row.id,
      isDelete: false,
      data: SyncPlanSyncHelper.commentRowToMap(row),
    );
  }

  @override
  Future<void> setDisputeResolved(String commentId, bool resolved) async {
    await (_db.update(_db.expenseComments)..where((c) => c.id.equals(commentId)))
        .write(
      ExpenseCommentsCompanion(isResolved: Value(resolved)),
    );
    _notifyExpensesUpdated();
    await _notifySync(commentId);
  }

  @override
  Future<void> deleteComment(String commentId) async {
    final existing = _onCommentMutated != null
        ? await (_db.select(_db.expenseComments)
              ..where((c) => c.id.equals(commentId)))
            .getSingleOrNull()
        : null;
    await (_db.delete(_db.expenseComments)..where((c) => c.id.equals(commentId)))
        .go();
    _notifyExpensesUpdated();
    if (existing != null) {
      await _onCommentMutated?.call(
        tripId: existing.tripId,
        entityType: SyncEntityType.expenseComment,
        entityId: commentId,
        isDelete: true,
      );
    }
  }

  ExpenseCommentModel _mapRow(ExpenseComment row) {
    return ExpenseCommentModel(
      id: row.id,
      expenseId: row.expenseId,
      tripId: row.tripId,
      authorTravelerId: row.authorTravelerId,
      authorName: row.authorName,
      body: row.body,
      isDispute: row.isDispute,
      isResolved: row.isResolved,
      createdAt: row.createdAt,
    );
  }
}
