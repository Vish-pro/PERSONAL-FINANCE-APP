import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:googleapis/sheets/v4.dart' as sheets;
import 'package:http/http.dart' as http;

import '../auth/google_auth.dart';
import '../config.dart';
import 'db.dart';
import 'sheet_parse.dart';

enum SyncState { idle, running, ok, error, signedOut, noSheet }

class SyncResult {
  const SyncResult({this.pulled = 0, this.pushed = 0, this.skipped = 0});
  final int pulled;
  final int pushed;

  /// Local entries not pushed because the sheet already had the same
  /// date, account, amount and description (usually from the nightly update).
  final int skipped;
}

/// Offline-first sync: the app reads and writes SQLite; this pulls the
/// sheet's rows in and appends local entries to the Transactions tab.
class SyncService extends ChangeNotifier {
  SyncService(this.db, this.auth);

  final AppDb db;
  final GoogleAuth auth;

  SyncState state = SyncState.idle;
  String? message;
  SyncResult? last;

  bool get busy => state == SyncState.running;

  void _set(SyncState s, [String? msg]) {
    state = s;
    message = msg;
    notifyListeners();
  }

  Future<String?> _sheetId() async {
    final fromSettings = await db.getSetting(SettingKey.sheetId);
    if (fromSettings != null && fromSettings.isNotEmpty) return fromSettings;
    return AppConfig.defaultSheetId.isEmpty ? null : AppConfig.defaultSheetId;
  }

  Future<SyncResult?> sync({bool interactive = false}) async {
    if (busy) return null;
    final sheetId = await _sheetId();
    if (sheetId == null) {
      _set(SyncState.noSheet, 'Add your sheet ID in Settings to sync.');
      return null;
    }
    _set(SyncState.running);
    http.Client? client;
    try {
      client = await auth.client(interactive: interactive);
      if (client == null) {
        _set(SyncState.signedOut, 'Sign in with Google in Settings to sync.');
        return null;
      }
      final api = sheets.SheetsApi(client);
      final result = await _run(api, sheetId);
      last = result;
      await db.setSetting(SettingKey.lastSync, DateTime.now().toIso8601String());
      _set(SyncState.ok);
      return result;
    } on Object catch (e, st) {
      debugPrint('Sync failed: $e\n$st');
      _set(SyncState.error, _describe(e));
      return null;
    } finally {
      client?.close();
    }
  }

  String _describe(Object e) {
    if (e is AuthConfigError) return e.message;
    if (e is sheets.DetailedApiRequestError) {
      if (e.status == 403) return 'Google refused access to the sheet (403). Check you signed in with the account that owns it.';
      if (e.status == 404) return 'Sheet not found. Check the sheet ID in Settings.';
      return 'Google Sheets error ${e.status}: ${e.message}';
    }
    return 'Sync failed: $e';
  }

  Future<SyncResult> _run(sheets.SheetsApi api, String sheetId) async {
    final got = await api.spreadsheets.values.batchGet(
      sheetId,
      ranges: [SheetLayout.transactionsRead, SheetLayout.cardValues, SheetLayout.loans],
      valueRenderOption: 'UNFORMATTED_VALUE',
      dateTimeRenderOption: 'SERIAL_NUMBER',
    );
    final ranges = got.valueRanges ?? const <sheets.ValueRange>[];
    List<List<Object?>> valuesAt(int i) =>
        i < ranges.length ? (ranges[i].values ?? const []) : const [];

    final remote = parseTransactions(valuesAt(0));
    final remoteBases = remote.map((t) => t.base).toSet();

    // Push local entries the sheet doesn't already have.
    final pending = await db.pendingTxns();
    final toPush = <Txn>[];
    final skipped = <Txn>[];
    for (final p in pending) {
      final b = baseKey(
          date: p.date,
          account: p.account,
          debit: p.debit,
          credit: p.credit,
          description: p.description);
      (remoteBases.contains(b) ? skipped : toPush).add(p);
    }
    final pushedRows = <SheetTxn>[];
    if (toPush.isNotEmpty) {
      final rows = [
        for (final p in toPush)
          SheetTxn(
            date: p.date,
            account: p.account,
            description: p.description,
            category: p.category,
            debit: p.debit,
            credit: p.credit,
            balanceAfter: p.balanceAfter,
            source: p.source.isEmpty ? 'App entry' : p.source,
            inferred: p.inferred,
            row: remote.length + pushedRows.length,
          ),
      ];
      await api.spreadsheets.values.append(
        sheets.ValueRange(values: [for (final r in rows) r.toSheetRow()]),
        sheetId,
        SheetLayout.transactionsAppend,
        valueInputOption: 'USER_ENTERED',
        insertDataOption: 'INSERT_ROWS',
      );
      pushedRows.addAll(rows);
    }

    final all = [...remote, ...pushedRows];
    final keys = uniqueKeys(all.map((t) => t.base));
    await db.replaceSynced(
      [
        for (var i = 0; i < all.length; i++)
          TxnsCompanion.insert(
            date: all[i].date,
            account: all[i].account,
            description: Value(all[i].description),
            category: Value(all[i].category),
            debit: Value(all[i].debit),
            credit: Value(all[i].credit),
            balanceAfter: Value(all[i].balanceAfter),
            source: Value(all[i].source),
            inferred: Value(all[i].inferred),
            seq: all[i].row,
            synced: const Value(true),
            dedupeKey: keys[i],
          ),
      ],
      resolvedLocalIds: [...toPush.map((t) => t.id), ...skipped.map((t) => t.id)],
    );

    await _applyCard(valuesAt(1));
    await _applyLoans(valuesAt(2));

    return SyncResult(
        pulled: remote.length, pushed: pushedRows.length, skipped: skipped.length);
  }

  /// B5 = credit limit, B6 = spent and not yet paid. A new B6 value replaces
  /// the app's running figure; an unchanged one keeps the app's additions.
  Future<void> _applyCard(List<List<Object?>> rows) async {
    Object? cell(int r) => r < rows.length && rows[r].isNotEmpty ? rows[r][0] : null;
    final limit = parseAmount(cell(0));
    if (limit != null && limit > 0) {
      await db.setSetting(SettingKey.cardLimit, limit.toString());
    }
    final used = parseAmount(cell(1));
    if (used != null) {
      final raw = used.toStringAsFixed(2);
      if (await db.getSetting('card_used_sheet_raw') != raw) {
        await db.setSetting('card_used_sheet_raw', raw);
        await db.setSetting(SettingKey.cardUsedBase, used.toString());
        await db.setSetting(SettingKey.cardUsedAt, DateTime.now().toIso8601String());
      }
    }
  }

  Future<void> _applyLoans(List<List<Object?>> rows) async {
    final loans = parseLoans(rows);
    if (loans.isEmpty) return;
    await db.replaceSheetLoans([
      for (final l in loans)
        LoansCompanion.insert(
          name: l.name,
          lender: Value(l.lender),
          principal: l.principal,
          emi: l.emi,
          tenure: l.tenure,
          paid: l.paid,
          amountPaid: l.amountPaid,
          amountLeft: l.amountLeft,
          status: Value(l.status),
          nextDue: Value(l.nextDue),
          fromSheet: const Value(true),
        ),
    ]);
  }
}
