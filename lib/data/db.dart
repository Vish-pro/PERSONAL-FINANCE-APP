import 'package:drift/drift.dart';
import 'package:drift_flutter/drift_flutter.dart';

import '../config.dart';

part 'db.g.dart';

/// Every transaction: rows pulled from the sheet (`synced = true`) and
/// entries made in the app that still wait to be pushed (`synced = false`).
@DataClassName('Txn')
class Txns extends Table {
  IntColumn get id => integer().autoIncrement()();
  DateTimeColumn get date => dateTime()();
  TextColumn get account => text()();
  TextColumn get description => text().withDefault(const Constant(''))();
  TextColumn get category => text().withDefault(const Constant('Other'))();
  RealColumn get debit => real().withDefault(const Constant(0))();
  RealColumn get credit => real().withDefault(const Constant(0))();
  RealColumn get balanceAfter => real().nullable()();
  TextColumn get source => text().withDefault(const Constant(''))();
  BoolColumn get inferred => boolean().withDefault(const Constant(false))();

  /// Order within the sheet; local entries sort after sheet rows of a day.
  IntColumn get seq => integer()();
  BoolColumn get synced => boolean().withDefault(const Constant(false))();
  TextColumn get dedupeKey => text().unique()();
  DateTimeColumn get createdAt =>
      dateTime().withDefault(currentDateAndTime)();
}

@DataClassName('Loan')
class Loans extends Table {
  IntColumn get id => integer().autoIncrement()();
  TextColumn get name => text().unique()();
  TextColumn get lender => text().withDefault(const Constant(''))();
  RealColumn get principal => real()();
  RealColumn get emi => real()();
  IntColumn get tenure => integer()();
  IntColumn get paid => integer()();
  RealColumn get amountPaid => real()();
  RealColumn get amountLeft => real()();
  TextColumn get status => text().withDefault(const Constant(''))();
  DateTimeColumn get nextDue => dateTime().nullable()();
  BoolColumn get fromSheet => boolean().withDefault(const Constant(false))();
}

@DataClassName('Budget')
class Budgets extends Table {
  TextColumn get category => text()();
  RealColumn get monthly => real()();

  @override
  Set<Column<Object>> get primaryKey => {category};
}

@DataClassName('Setting')
class Settings extends Table {
  TextColumn get key => text()();
  TextColumn get value => text()();

  @override
  Set<Column<Object>> get primaryKey => {key};
}

/// Keys used in [Settings].
abstract final class SettingKey {
  static const sheetId = 'sheet_id';
  static const cardAccount = 'card_account';
  static const cardLimit = 'card_limit';
  static const cardUsedBase = 'card_used_base';
  static const cardUsedAt = 'card_used_at';
  static const cardBillDay = 'card_bill_day';
  static const cardDueDay = 'card_due_day';
  static const cardWarnPct = 'card_warn_pct';
  static const lastSync = 'last_sync';

  /// Rules tab as last read, plus rules set in the app (JSON).
  static const categoryRules = 'category_rules';

  /// Categories changed in the app that still have to reach the sheet (JSON).
  static const categoryChanges = 'category_changes';

  /// Sheet rows to rewrite with a fuller statement narration (JSON).
  static const statementFixes = 'statement_fixes';
}

@DriftDatabase(tables: [Txns, Loans, Budgets, Settings])
class AppDb extends _$AppDb {
  AppDb([QueryExecutor? e]) : super(e ?? driftDatabase(name: AppConfig.dbName));

  @override
  int get schemaVersion => 1;

  // ---------- settings ----------
  Stream<Map<String, String>> watchSettings() =>
      select(settings).watch().map((rows) => {for (final r in rows) r.key: r.value});

  Future<String?> getSetting(String key) async =>
      (await (select(settings)..where((s) => s.key.equals(key))).getSingleOrNull())
          ?.value;

  Future<void> setSetting(String key, String? value) async {
    if (value == null || value.isEmpty) {
      await (delete(settings)..where((s) => s.key.equals(key))).go();
    } else {
      await into(settings).insertOnConflictUpdate(
          SettingsCompanion.insert(key: key, value: value));
    }
  }

  // ---------- transactions ----------
  Stream<List<Txn>> watchTxns() => (select(txns)
        ..orderBy([(t) => OrderingTerm.asc(t.date), (t) => OrderingTerm.asc(t.seq)]))
      .watch();

  Future<List<Txn>> pendingTxns() =>
      (select(txns)..where((t) => t.synced.equals(false))).get();

  Future<void> addLocalTxn(TxnsCompanion entry) => into(txns).insert(entry);

  Future<void> setCategory(Iterable<int> ids, String category) =>
      (update(txns)..where((t) => t.id.isIn(ids))).write(TxnsCompanion(category: Value(category)));

  Future<void> updateTxnText(int id, {required String description, double? balanceAfter, required String source}) =>
      (update(txns)..where((t) => t.id.equals(id))).write(TxnsCompanion(
        description: Value(description),
        balanceAfter: balanceAfter == null ? const Value.absent() : Value(balanceAfter),
        source: Value(source),
      ));

  Future<void> deletePending(int id) =>
      (delete(txns)..where((t) => t.id.equals(id) & t.synced.equals(false))).go();

  /// Replaces every synced row with the sheet's current contents and removes
  /// the local entries that were pushed or found to be already present.
  Future<void> replaceSynced(
    List<TxnsCompanion> sheetRows, {
    required Iterable<int> resolvedLocalIds,
  }) =>
      transaction(() async {
        await (delete(txns)
              ..where((t) => t.synced.equals(true) | t.id.isIn(resolvedLocalIds)))
            .go();
        await batch((b) => b.insertAll(txns, sheetRows));
      });

  // ---------- loans ----------
  Stream<List<Loan>> watchLoans() => (select(loans)
        ..orderBy([(l) => OrderingTerm.asc(l.status), (l) => OrderingTerm.asc(l.name)]))
      .watch();

  Future<void> replaceSheetLoans(List<LoansCompanion> rows) => transaction(() async {
        await (delete(loans)..where((l) => l.fromSheet.equals(true))).go();
        for (final r in rows) {
          await into(loans).insert(r, mode: InsertMode.insertOrReplace);
        }
      });

  Future<void> upsertLoan(LoansCompanion row) =>
      into(loans).insert(row, mode: InsertMode.insertOrReplace);

  Future<void> deleteLoan(int id) => (delete(loans)..where((l) => l.id.equals(id))).go();

  // ---------- budgets ----------
  Stream<Map<String, double>> watchBudgets() => select(budgets)
      .watch()
      .map((rows) => {for (final r in rows) r.category: r.monthly});

  Future<void> setBudget(String category, double? monthly) async {
    if (monthly == null || monthly <= 0) {
      await (delete(budgets)..where((b) => b.category.equals(category))).go();
    } else {
      await into(budgets).insertOnConflictUpdate(
          BudgetsCompanion.insert(category: category, monthly: monthly));
    }
  }
}
