import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:finance_app/auth/google_auth.dart';
import 'package:finance_app/data/db.dart';
import 'package:finance_app/main.dart';
import 'package:finance_app/ui/app_data.dart';
import 'package:finance_app/ui/import_page.dart';
import 'dart:io';
import 'package:finance_app/ui/pivot_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:intl/date_symbol_data_local.dart';
import 'package:material_ui/material_ui.dart';

class _NoAuth extends GoogleAuth {
  _NoAuth() : super.base();
  @override
  bool get signedIn => false;
  @override
  String? get label => null;
  @override
  Future<void> restore() async {}
  @override
  Future<void> signIn() async {}
  @override
  Future<void> signOut() async {}
  @override
  Future<http.Client?> client({bool interactive = false}) async => null;
}

Future<AppData> _sampleData() async {
  final db = AppDb(NativeDatabase.memory());
  final today = DateTime.now();
  var seq = 0;
  Future<void> add(int daysAgo, String acct, String desc, String cat,
      {double debit = 0, double credit = 0, double? bal}) {
    final d = DateTime(today.year, today.month, today.day - daysAgo);
    return db.into(db.txns).insert(TxnsCompanion.insert(
          date: d,
          account: acct,
          description: Value(desc),
          category: Value(cat),
          debit: Value(debit),
          credit: Value(credit),
          balanceAfter: Value(bal),
          seq: seq++,
          synced: const Value(true),
          dedupeKey: 'k$seq',
        ));
  }

  await add(20, 'Demo Savings ••1111', 'Salary', 'Income · Salary', credit: 40000, bal: 52000);
  await add(6, 'Demo Savings ••1111', 'Groceries run', 'Groceries', debit: 1800, bal: 50200);
  await add(2, 'Demo Savings ••1111', 'Dinner', 'Food & dining', debit: 950);
  await add(1, 'Other Bank ••2222', 'Opening', 'Other', bal: 8000);
  await add(1, 'Demo Credit Card ••3333', 'Streaming', 'Subscriptions', debit: 199);
  await db.setSetting(SettingKey.cardLimit, '20000');
  await db.setSetting(SettingKey.cardUsedBase, '5600');
  await db.setBudget('Food & dining', 6000);
  await db.setBudget('Groceries', 5000);
  await db.into(db.loans).insert(LoansCompanion.insert(
      name: 'Demo loan', principal: 12000, emi: 2000, tenure: 6, paid: 2, amountPaid: 4000, amountLeft: 8000));
  return AppData(db, _NoAuth());
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  setUpAll(() => initializeDateFormatting('en_IN'));

  for (final size in const [Size(400, 860), Size(1280, 800)]) {
    testWidgets('every tab renders at ${size.width.toInt()} px', (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final data = await tester.runAsync(_sampleData);
      await tester.pumpWidget(FinanceApp(data: data!));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();

      expect(find.text('Demo Savings ••1111'), findsWidgets);
      for (final tab in ['Spending', 'Card', 'EMIs', 'Overview']) {
        await tester.tap(find.text(tab).last);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
      // Spending: latest list, View all, reports.
      await tester.tap(find.text('Spending').last);
      await tester.pumpAndSettle();
      expect(find.text('Latest spending'), findsOneWidget);
      // Change an entry's category from its row.
      await tester.tap(find.text('Dinner').first);
      await tester.pumpAndSettle();
      expect(find.text('Always use this for this payee'), findsOneWidget);
      await tester.tap(find.byType(DropdownButtonFormField<String>).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Groceries').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Save'));
      for (var i = 0; i < 10 && find.text('Always use this for this payee').evaluate().isNotEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pumpAndSettle();
      }
      expect(find.text('Always use this for this payee'), findsNothing);
      expect(data.txns.firstWhere((t) => t.description == 'Dinner').category, 'Groceries');
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('View all'));
      await tester.pumpAndSettle();
      expect(find.text('All spending'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Reports'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('This month vs last month'));
      await tester.pumpAndSettle();
      expect(find.text('Pivot'), findsOneWidget);
      expect(tester.takeException(), isNull);
      final cellTap = find.descendant(of: find.byType(PivotTable), matching: find.byType(InkWell)).first;
      await tester.ensureVisible(cellTap);
      await tester.pumpAndSettle();
      await tester.tap(cellTap);
      await tester.pumpAndSettle();
      expect(find.textContaining('entr'), findsWidgets);
      expect(tester.takeException(), isNull);
      Navigator.of(tester.element(find.byType(DraggableScrollableSheet))).pop();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.byIcon(Icons.show_chart).last, 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.byIcon(Icons.show_chart).last);
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(find.text('Categories by month (pivot)'), 200,
          scrollable: find.byType(Scrollable).first);
      await tester.tap(find.text('Categories by month (pivot)'));
      await tester.pumpAndSettle();
      expect(find.text('Pivot'), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('All shops'));
      await tester.pumpAndSettle();
      expect(find.text('Shops and payees'), findsOneWidget);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();
      for (var i = 0; i < 3; i++) {
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      for (var i = 0; i < 20 && data.savedReports.isEmpty; i++) {
        await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
        await tester.pumpAndSettle();
      }
      expect(data.savedReports, isNotEmpty);

      await tester.tap(find.text('Card').last);
      await tester.pumpAndSettle();
      expect(find.textContaining('close to 30%'), findsOneWidget); // 5600/20000 = 28%

      await tester.tap(find.text('Add'));
      await tester.pumpAndSettle();
      expect(find.text('Add entry'), findsOneWidget);
      await tester.runAsync(() => data.db.close());
    });
  }

  testWidgets('importing a statement adds new lines and skips ones already in', (tester) async {
    tester.view.physicalSize = const Size(420, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final data = (await tester.runAsync(_sampleData))!;
    final bytes = File('test/fixtures/statements/hdfc_sample.csv').readAsBytesSync();
    // One line of the made-up statement is already in the app, as the mail update would add it.
    await tester.runAsync(() => data.db.into(data.db.txns).insert(TxnsCompanion.insert(
          date: DateTime(2026, 4, 1),
          account: 'HDFC 0000',
          description: const Value('UPI · TEST CAFE'),
          category: const Value('Food & dining'),
          debit: const Value(250),
          seq: 99,
          synced: const Value(true),
          dedupeKey: 'mail1',
        )));
    await tester.pumpWidget(MaterialApp(
      home: AppScope(data: data, child: ImportPage(pick: () async => (name: 'statement.csv', bytes: bytes))),
    ));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Choose file'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 100)));
    await tester.pumpAndSettle();
    expect(find.text('6 new · 1 already in the app'), findsOneWidget);
    await tester.tap(find.text('Add 6 entries'));
    for (var i = 0; i < 20 && find.byType(SnackBar).evaluate().isEmpty; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(find.text('6 new, 1 skipped as duplicates.'), findsOneWidget);
    final pending = await tester.runAsync(data.db.pendingTxns);
    expect(pending, hasLength(6));
    expect(pending!.every((t) => t.account == 'HDFC 0000' && t.source.contains('HDFC statement (Excel)')), isTrue);
    await tester.runAsync(() async => data.db.close());
  });
}
