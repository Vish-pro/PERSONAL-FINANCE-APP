import 'dart:convert';

import 'package:drift/drift.dart' show Value, driftRuntimeOptions;
import 'package:drift/native.dart';
import 'package:finance_app/auth/google_auth.dart';
import 'package:finance_app/data/db.dart';
import 'package:finance_app/data/sync.dart';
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
}
