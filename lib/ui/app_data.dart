import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';

import '../auth/google_auth.dart';
import '../data/db.dart';
import '../data/sync.dart';
import '../logic/finance.dart';
import '../logic/report.dart';

/// Holds the latest database contents and the derived figures every screen
/// uses, recomputed when the underlying tables change.
class AppData extends ChangeNotifier {
  AppData(this.db, this.auth) : sync = SyncService(db, auth) {
    _subs.addAll([
      db.watchTxns().listen((v) {
        txns = v;
        _derive();
      }),
      db.watchSettings().listen((v) {
        settings = v;
        _derive();
      }),
      db.watchBudgets().listen((v) {
        budgets = v;
        notifyListeners();
      }),
      db.watchLoans().listen((v) {
        loans = v;
        notifyListeners();
      }),
    ]);
  }

  final AppDb db;
  final GoogleAuth auth;
  final SyncService sync;
  final List<StreamSubscription<Object?>> _subs = [];

  List<Txn> txns = const [];
  Map<String, String> settings = const {};
  Map<String, double> budgets = const {};
  List<Loan> loans = const [];

  // derived
  List<Movement> movements = const [];
  Map<String, Map<DateTime, double>> eod = const {};
  Map<String, LatestBalance> latest = const {};
  List<String> bankAccounts = const [];
  String? cardAccount;

  /// Spending rows, newest first.
  List<SpendItem> spend = const [];

  void _derive() {
    final configuredCard = settings[SettingKey.cardAccount];
    movements = [
      for (final t in txns)
        Movement(
          date: t.date,
          account: t.account,
          category: t.category,
          debit: t.debit,
          credit: t.credit,
          balanceAfter: t.balanceAfter,
        ),
    ];
    spend = groupMerchants([
      for (final t in txns.reversed)
        ?toSpendItem(
          date: t.date,
          account: t.account,
          category: t.category,
          description: t.description,
          debit: t.debit,
          credit: t.credit,
          ref: t,
        ),
    ]);
    final accounts = <String>{for (final t in txns) t.account}.toList()..sort();
    final cards = accounts.where((a) => isCardAccount(a, configured: configuredCard));
    cardAccount = configuredCard?.isNotEmpty == true
        ? configuredCard
        : (cards.isEmpty ? null : cards.first);
    bankAccounts = accounts.where((a) => a != cardAccount).toList();
    eod = endOfDayBalances(movements.where((m) => m.account != cardAccount));
    latest = latestBalances(eod);
    notifyListeners();
  }

  double? _num(String key) => double.tryParse(settings[key] ?? '');

  double? get cardLimit => _num(SettingKey.cardLimit);
  double get cardUsed => _num(SettingKey.cardUsedBase) ?? 0;
  DateTime? get cardUsedAt => DateTime.tryParse(settings[SettingKey.cardUsedAt] ?? '');
  int get cardDueDay => int.tryParse(settings[SettingKey.cardDueDay] ?? '') ?? 12;
  int get cardBillDay => int.tryParse(settings[SettingKey.cardBillDay] ?? '') ?? 22;
  double get cardWarnPct => _num(SettingKey.cardWarnPct) ?? 30;
  DateTime? get lastSync => DateTime.tryParse(settings[SettingKey.lastSync] ?? '');

  double get totalBank => latest.values.fold(0, (s, b) => s + b.balance);

  List<String> get categories {
    final seen = <String>{...defaultSpendCategories, ...defaultOtherCategories};
    for (final t in txns) {
      seen.add(t.category);
    }
    return seen.toList();
  }

  /// The latest expenses (debits only), newest first.
  List<Txn> latestSpending(int n) => [
        for (final i in spend)
          if (i.amount > 0 && i.ref is Txn) i.ref! as Txn,
      ].take(n).toList();

  static const _savedReportsKey = 'saved_reports';

  List<SavedReport> get savedReports => decodeSavedReports(settings[_savedReportsKey]);

  Future<void> _saveReports(List<SavedReport> list) =>
      db.setSetting(_savedReportsKey, encodeSavedReports(list));

  Future<void> recordReport(ReportSpec spec) =>
      _saveReports(recordReportUse(savedReports, spec, DateTime.now()));

  Future<void> pinReport(ReportSpec spec, bool pinned) =>
      _saveReports(setReportPinned(savedReports, spec, pinned, DateTime.now()));

  Future<void> forgetReport(ReportSpec spec) => _saveReports(removeSavedReport(savedReports, spec));

  int get pendingCount => txns.where((t) => !t.synced).length;

  /// Adds an entry made in the app. For bank accounts the balance after is
  /// worked out from the last known balance when the entry is the newest.
  Future<void> addEntry({
    required DateTime date,
    required String account,
    required String description,
    required String category,
    required double debit,
    required double credit,
  }) async {
    double? balanceAfter;
    final last = latest[account];
    if (account != cardAccount && last != null && !date.isBefore(last.asOf)) {
      balanceAfter = last.balance + credit - debit;
    }
    await db.addLocalTxn(TxnsCompanion.insert(
      date: dayOf(date),
      account: account,
      description: Value(description),
      category: Value(category),
      debit: Value(debit),
      credit: Value(credit),
      balanceAfter: Value(balanceAfter),
      source: const Value('App entry'),
      seq: DateTime.now().millisecondsSinceEpoch,
      dedupeKey: 'local:${DateTime.now().microsecondsSinceEpoch}',
    ));
    if (account == cardAccount) await _adjustCardUsed(debit - credit);
  }

  Future<void> deletePending(Txn t) async {
    await db.deletePending(t.id);
    if (t.account == cardAccount) await _adjustCardUsed(t.credit - t.debit);
  }

  Future<void> _adjustCardUsed(double delta) =>
      db.setSetting(SettingKey.cardUsedBase, (cardUsed + delta).toString());

  Future<void> setCardUsed(double v) async {
    await db.setSetting(SettingKey.cardUsedBase, v.toString());
    await db.setSetting(SettingKey.cardUsedAt, DateTime.now().toIso8601String());
  }

  @override
  void dispose() {
    for (final s in _subs) {
      s.cancel();
    }
    sync.dispose();
    super.dispose();
  }
}

/// Makes [AppData] available to the widget tree.
class AppScope extends InheritedNotifier<AppData> {
  const AppScope({super.key, required AppData data, required super.child})
      : super(notifier: data);

  static AppData of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppScope>()!.notifier!;
}
