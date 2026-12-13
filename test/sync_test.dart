import 'dart:convert';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:finance_app/auth/google_auth.dart';
import 'package:finance_app/data/db.dart';
import 'package:finance_app/data/sheet_parse.dart' show baseKey, parseSheetDate;
import 'package:finance_app/logic/statement.dart' show StatementFix, encodeFixes, decodeFixes;
import 'package:finance_app/data/sync.dart';
import 'package:finance_app/logic/rules.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

/// Fake Sheets backend holding made-up rows (serial-number dates).
class FakeSheet {
  List<List<Object?>> txns = [
    [46000, 'Test Bank ••0001', 'Opening', 'Other', '', '', 10000, 'Statement', ''],
    [46001, 'Test Bank ••0001', 'Lunch', 'Food & dining', 250, '', 9750, 'Alert email', ''],
    [46001, 'Test Bank ••0001', 'Lunch', 'Food & dining', 250, '', 9500, 'Alert email', ''],
    [46002, 'Test Card ••0002', 'Movie', 'Entertainment', 400, '', '', 'Alert email', ''],
  ];
  Object cardLimit = 50000;
  Object cardUsed = 1200;
  final appended = <List<Object?>>[];
  int appendCalls = 0;

  /// Rules tab rows (header first); null = no Rules tab.
  List<List<Object?>>? rules;
  final rulesAppended = <List<Object?>>[];
  final cellWrites = <String, Object?>{};

  http.Client client() => MockClient((req) async {
        final path = Uri.decodeComponent(req.url.path);
        if (req.method == 'GET' && path.endsWith('/values:batchGet')) {
          return http.Response(
            jsonEncode({
              'valueRanges': [
                {'values': [...txns, ...appended]},
                {
                  'values': [
                    [cardLimit],
                    [cardUsed],
                  ],
                },
                {
                  'values': [
                    ['Sample loan', 'Lender X', 12000, 2000, 6, '', '', 2, 0, 2, 4000, 'Active', 4, 8000, 46030, ''],
                  ],
                },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        if (req.method == 'GET' && path.contains('/values/Rules')) {
          if (rules == null) {
            return http.Response(jsonEncode({'error': {'code': 400, 'message': 'Unable to parse range'}}), 400,
                headers: {'content-type': 'application/json'});
          }
          return http.Response(jsonEncode({'values': rules}), 200, headers: {'content-type': 'application/json'});
        }
        if (req.method == 'POST' && path.endsWith('/values:batchUpdate')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          for (final d in (body['data'] as List)) {
            final m = d as Map<String, dynamic>;
            final v = ((m['values'] as List).first as List).first;
            cellWrites[m['range'] as String] = v;
            final row = RegExp(r'^Transactions!D(\d+)$').firstMatch(m['range'] as String);
            if (row != null) txns[int.parse(row.group(1)!) - 2][3] = v;
          }
          return http.Response('{}', 200, headers: {'content-type': 'application/json'});
        }
        if (req.method == 'POST' && path.contains('/values/Rules') && path.contains(':append')) {
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          for (final r in (body['values'] as List)) {
            rulesAppended.add(List<Object?>.from(r as List));
          }
          return http.Response('{}', 200, headers: {'content-type': 'application/json'});
        }
        if (req.method == 'POST' && path.contains(':append')) {
          appendCalls++;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          for (final r in (body['values'] as List)) {
            appended.add(List<Object?>.from(r as List));
          }
          return http.Response('{}', 200, headers: {'content-type': 'application/json'});
        }
        return http.Response('not found $path', 404);
      });
}

class FakeAuth extends GoogleAuth {
  FakeAuth(this.sheet) : super.base();
  final FakeSheet sheet;
  @override
  bool get signedIn => true;
  @override
  String? get label => 'test';
  @override
  Future<void> restore() async {}
  @override
  Future<void> signIn() async {}
  @override
  Future<void> signOut() async {}
  @override
  Future<http.Client?> client({bool interactive = false}) async => sheet.client();
}

void main() {
  driftRuntimeOptions.dontWarnAboutMultipleDatabases = true;
  late AppDb db;
  late FakeSheet sheet;
  late SyncService sync;

  setUp(() async {
    db = AppDb(NativeDatabase.memory());
    sheet = FakeSheet();
    sync = SyncService(db, FakeAuth(sheet));
    await db.setSetting(SettingKey.sheetId, 'test-sheet');
  });
  tearDown(() => db.close());

  Future<List<Txn>> all() => db.select(db.txns).get();

  test('pull keeps identical same-day rows and reads card and loans', () async {
    final r = await sync.sync();
    expect(sync.message, isNull);
    expect(r!.pulled, 4);
    expect(await all(), hasLength(4));
    expect(await db.getSetting(SettingKey.cardLimit), '50000.0');
    expect(await db.getSetting(SettingKey.cardUsedBase), '1200.0');
    final loans = await db.select(db.loans).get();
    expect(loans.single.amountLeft, 8000);
  });

  test('local entry is pushed once, then lives as a synced row', () async {
    await sync.sync();
    await db.addLocalTxn(TxnsCompanion.insert(
      date: DateTime(2026, 1, 10),
      account: 'Test Bank ••0001',
      seq: 1 << 40,
      dedupeKey: 'local:1',
    ));
    final r = await sync.sync();
    expect(r!.pushed, 1);
    expect(sheet.appended.single[0], '2026-01-10');
    expect(await db.pendingTxns(), isEmpty);
    expect(await all(), hasLength(5));

    // A second sync doesn't push it again.
    await sync.sync();
    expect(sheet.appendCalls, 1);
    expect(await all(), hasLength(5));
  });

  test('entry already added by the nightly update is not pushed', () async {
    await db.addLocalTxn(TxnsCompanion.insert(
      date: DateTime(2025, 12, 10), // serial 46001
      account: 'Test Bank ••0001',
      description: const Value('lunch'),
      debit: const Value(250),
      seq: 1 << 40,
      dedupeKey: 'local:2',
    ));
    final r = await sync.sync();
    expect(r!.pushed, 0);
    expect(r.skipped, 1);
    expect(sheet.appendCalls, 0);
    expect(await all(), hasLength(4));
  });

  test('rows removed from the sheet disappear locally', () async {
    await sync.sync();
    sheet.txns.removeLast();
    await sync.sync();
    expect(await all(), hasLength(3));
  });

  test('unchanged sheet card figure keeps app additions; a new one replaces them', () async {
    await sync.sync();
    await db.setSetting(SettingKey.cardUsedBase, '1600.0'); // app added ₹400
    await sync.sync();
    expect(await db.getSetting(SettingKey.cardUsedBase), '1600.0');
    sheet.cardUsed = '₹2,000';
    await sync.sync();
    expect(await db.getSetting(SettingKey.cardUsedBase), '2000.0');
  });

  test('missing sheet id is reported, not thrown', () async {
    await db.setSetting(SettingKey.sheetId, null);
    expect(await sync.sync(), isNull);
    expect(sync.state, SyncState.noSheet);
  });

  group('categories', () {
    setUp(() {
      sheet.txns = [
        [46000, 'Test Bank ••0001', 'UPI · DEMO BAKERY', '', 120, '', 9880, 'Alert email', ''],
        [46001, 'Test Bank ••0001', 'UPI · TEST MART · petrol', '', 500, '', 9380, 'Alert email', ''],
        [46002, 'Test Bank ••0001', 'UPI · NOBODY KNOWN', '', 50, '', 9330, 'Alert email', ''],
        [46003, 'Test Bank ••0001', 'UPI · TEST MART', 'Shops & merchants (UPI)', 80, '', 9250, 'Alert email', ''],
        [46004, 'Test Bank ••0001', 'UPI · DEMO BAKERY', 'Food & dining', 90, '', 9160, 'Alert email', ''],
      ];
      sheet.rules = [
        ['Type', 'Match', 'Direction', 'Amount (₹)', 'Category', 'Who', 'Source', 'Notes', 'Short forms (SBI 8 / Canara 9)', 'Times seen'],
        ['Payee', 'DEMO BAKERY', 'Debit', '', 'Food & dining', '', 'Past rows', '', '', 2],
        ['Payee', 'TEST MART', 'Debit', '', 'Shops & merchants (UPI)', '', 'Past rows', '', '', 3],
        ['Keyword', 'petrol, fuel', 'Debit', '', 'Fuel & vehicle', '', 'Suggested', ''],
      ];
    });

    test('blank categories are filled from the Rules tab and written back', () async {
      final r = await sync.sync();
      expect(sync.message, isNull);
      expect(r!.categorised, 2);
      expect(sheet.cellWrites, {'Transactions!D2': 'Food & dining', 'Transactions!D3': 'Fuel & vehicle'});
      final cats = {for (final t in await all()) t.description: t.category};
      expect(cats['UPI · NOBODY KNOWN'], 'Uncategorized');
      expect(cats['UPI · TEST MART · petrol'], 'Fuel & vehicle');
      expect(await db.getSetting(SettingKey.categoryRules), contains('DEMO BAKERY'));
    });

    test('a category changed in the app updates the rule, past rows and the sheet', () async {
      await sync.sync();
      final mart = (await all()).firstWhere((t) => t.description == 'UPI · TEST MART');
      await db.setSetting(SettingKey.categoryChanges, encodeChanges([
        CategoryChange(
          base: baseKey(date: mart.date, account: mart.account, debit: mart.debit, credit: mart.credit, description: mart.description),
          payee: 'TEST MART',
          direction: RuleDirection.debit,
          category: 'Groceries',
          applyToPayee: true,
        ),
      ]));
      sheet.cellWrites.clear();
      await sync.sync();
      expect(sync.message, isNull);
      // Both TEST MART rows change; the rule row is updated in place.
      expect(sheet.cellWrites['Transactions!D3'], 'Groceries');
      expect(sheet.cellWrites['Transactions!D5'], 'Groceries');
      expect(sheet.cellWrites['Rules!E3'], 'Groceries');
      expect(sheet.cellWrites['Rules!G3'], 'Set in app');
      expect(sheet.rulesAppended, isEmpty);
      expect(await db.getSetting(SettingKey.categoryChanges), anyOf(isNull, '[]'));
      final cats = [for (final t in await all()) if (t.description.contains('TEST MART')) t.category];
      expect(cats, ['Groceries', 'Groceries']);
    });

    test('a rule for a new payee is added to the tab; no tab means no failure', () async {
      await sync.sync();
      final x = (await all()).firstWhere((t) => t.description == 'UPI · NOBODY KNOWN');
      await db.setSetting(SettingKey.categoryChanges, encodeChanges([
        CategoryChange(
          base: baseKey(date: x.date, account: x.account, debit: x.debit, credit: x.credit, description: x.description),
          payee: 'NOBODY KNOWN',
          direction: RuleDirection.debit,
          category: 'Gifts',
          applyToPayee: true,
        ),
      ]));
      await sync.sync();
      expect(sheet.rulesAppended.single.take(7), ['Payee', 'NOBODY KNOWN', 'Debit', '', 'Gifts', '', 'Set in app']);

      sheet.rules = null;
      final r = await sync.sync();
      expect(sync.message, isNull);
      expect(r, isNotNull);
    });
  });

  test('a fuller Excel narration rewrites a PDF-imported row in the sheet', () async {
    final base = baseKey(
        date: parseSheetDate(46002)!, account: 'Test Card ••0002', debit: 400, credit: 0, description: 'Movie');
    await db.setSetting(SettingKey.statementFixes,
        encodeFixes([StatementFix(base: base, description: 'UPI · TEST CINEMA (movie)', balanceAfter: 99, source: 'statement (Excel)')]));
    await sync.sync();
    expect(sheet.cellWrites['Transactions!C5'], 'UPI · TEST CINEMA (movie)');
    expect(sheet.cellWrites['Transactions!G5'], 99);
    expect(sheet.cellWrites['Transactions!H5'], 'statement (Excel)');
    expect(decodeFixes(await db.getSetting(SettingKey.statementFixes)), isEmpty);
    final row = (await all()).firstWhere((t) => t.debit == 400);
    expect(row.description, 'UPI · TEST CINEMA (movie)');
  });
}
