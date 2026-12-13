import 'dart:async';

import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';

import '../auth/google_auth.dart';
import '../data/db.dart';
import '../data/sync.dart';
import '../logic/finance.dart';
import '../logic/report.dart';
import '../logic/rules.dart';
import '../config.dart';
import '../data/sheet_parse.dart' show baseKey;
import '../data/tracker_sheet.dart' show starterRulesRows;
import '../logic/statement.dart';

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

  String? _rulesRaw;
  Categoriser _categoriser = Categoriser(const []);

  /// Category rules from the sheet's Rules tab plus those set in the app.
  Categoriser get categoriser {
    final raw = settings[SettingKey.categoryRules];
    if (raw != _rulesRaw || _categoriser.isEmpty) {
      _rulesRaw = raw;
      final rules = decodeRules(raw);
      // The shared build starts with the starter rules until its sheet is read.
      _categoriser = Categoriser(
          rules.isEmpty && AppConfig.isShare ? parseRules(starterRulesRows()) : rules);
    }
    return _categoriser;
  }

  /// Everything in the app, as the statement import's duplicate check sees it.
  List<KnownTxn> get knownTxns => [
        for (final t in txns)
          KnownTxn(
            id: t.id,
            date: t.date,
            account: t.account,
            description: t.description,
            debit: t.debit,
            credit: t.credit,
            source: t.source,
          ),
      ];

  /// Adds the ticked statement lines to [account]. Lines that replace a
  /// PDF-imported line (an Excel copy of the same statement) update it.
  /// Returns how many were added and updated.
  Future<({int added, int updated})> importStatement(
    List<ImportCandidate> lines, {
    required String account,
    required String? bank,
    required StatementFormat format,
  }) async {
    var added = 0, updated = 0;
    final now = DateTime.now();
    final fixes = <StatementFix>[];
    await db.transaction(() async {
      for (final c in lines) {
        final e = c.entry;
        final source = sourceLabel(bank: bank, format: format, ref: e.ref);
        final old = c.replaces;
        if (old != null) {
          final t = txns.where((x) => x.id == old.id).firstOrNull;
          if (t == null || (t.description == e.description && t.balanceAfter == e.balance)) continue;
          if (!t.synced) {
            await db.updateTxnText(t.id, description: e.description, balanceAfter: e.balance, source: source);
          } else {
            fixes.add(StatementFix(
              base: baseKey(date: t.date, account: t.account, debit: t.debit, credit: t.credit, description: t.description),
              description: e.description,
              balanceAfter: e.balance,
              source: source,
            ));
            await db.updateTxnText(t.id, description: e.description, balanceAfter: e.balance, source: source);
          }
          updated++;
          continue;
        }
        if (!c.selected) continue;
        final category = suggestCategory(e.description, debit: e.debit, credit: e.credit) ?? uncategorized;
        await db.addLocalTxn(TxnsCompanion.insert(
          date: e.date,
          account: account,
          description: Value(e.description),
          category: Value(category),
          debit: Value(e.debit),
          credit: Value(e.credit),
          balanceAfter: Value(e.balance),
          source: Value(source),
          seq: now.millisecondsSinceEpoch + added,
          dedupeKey: 'import:${now.microsecondsSinceEpoch}:$added',
        ));
        added++;
      }
    });
    if (fixes.isNotEmpty) {
      final queued = decodeFixes(await db.getSetting(SettingKey.statementFixes));
      await db.setSetting(SettingKey.statementFixes, encodeFixes([...queued, ...fixes]));
    }
    if (added > 0 || updated > 0) unawaited(sync.sync());
    return (added: added, updated: updated);
  }

  String? suggestCategory(String description, {required double debit, required double credit}) =>
      description.trim().isEmpty
          ? null
          : categoriser.categorise(description: description, debit: debit, credit: credit);

  /// Other entries a payee rule for [t] would cover.
  List<Txn> samePayeeAs(Txn t) {
    final payee = payeeOf(t.description);
    if (payee.isEmpty) return const [];
    final dir = directionOf(t.debit, t.credit);
    return [
      for (final x in txns)
        if (x.id != t.id && directionOf(x.debit, x.credit) == dir && samePayee(payee, x.description)) x,
    ];
  }

  /// Sets [t]'s category on this device now and in the sheet on the next sync.
  /// With [applyToPayee], every entry with the same payee changes too and a
  /// payee rule is saved, so future entries get this category.
  Future<void> changeCategory(Txn t, String category, {required bool applyToPayee}) async {
    final payee = payeeOf(t.description);
    final all = applyToPayee && payee.isNotEmpty;
    await db.setCategory([t.id, if (all) ...samePayeeAs(t).map((x) => x.id)], category);
    final change = CategoryChange(
      base: baseKey(
          date: t.date, account: t.account, debit: t.debit, credit: t.credit, description: t.description),
      payee: payee,
      direction: directionOf(t.debit, t.credit),
      category: category,
      applyToPayee: all,
    );
    final pending = decodeChanges(await db.getSetting(SettingKey.categoryChanges));
    await db.setSetting(SettingKey.categoryChanges, encodeChanges([...pending, change]));
    if (all) {
      final rules = decodeRules(await db.getSetting(SettingKey.categoryRules));
      await db.setSetting(SettingKey.categoryRules, encodeRules(mergeRule(rules, change.rule)));
    }
    unawaited(sync.sync());
  }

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
