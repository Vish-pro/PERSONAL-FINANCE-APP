import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:googleapis/sheets/v4.dart' as sheets;
import 'package:http/http.dart' as http;

import '../auth/google_auth.dart';
import '../config.dart';
import '../logic/rules.dart';
import 'db.dart';
import 'sheet_parse.dart';
import 'tracker_sheet.dart';
import '../logic/statement.dart' show decodeFixes, encodeFixes;

enum SyncState { idle, running, ok, error, signedOut, noSheet }

class SyncResult {
  const SyncResult({this.pulled = 0, this.pushed = 0, this.skipped = 0, this.categorised = 0});
  final int pulled;
  final int pushed;

  /// Sheet rows whose category was set or changed by a rule this sync.
  final int categorised;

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
    var sheetId = await _sheetId();
    if (sheetId == null && !AppConfig.isShare) {
      _set(SyncState.noSheet, 'Add your sheet ID in Settings to sync.');
      return null;
    }
    _set(SyncState.running);
    http.Client? client;
    try {
      client = await auth.client(interactive: interactive);
      if (client == null) {
        _set(SyncState.signedOut,
            AppConfig.isShare ? 'Sign in with Google to start.' : 'Sign in with Google in Settings to sync.');
        return null;
      }
      if (sheetId == null) {
        // Shared build: find or make the tracker in the person's own Drive.
        sheetId = await findOrCreateTracker(client);
        await db.setSetting(SettingKey.sheetId, sheetId);
      }
      final api = sheets.SheetsApi(client);
      final result = await _run(api, sheetId);
      last = result;
      await db.setSetting(SettingKey.lastSync, DateTime.now().toIso8601String());
      _set(SyncState.ok);
      return result;
    } on Object catch (e, st) {
      debugPrint('Sync failed: $e\n$st');
      if (AppConfig.isShare && e is sheets.DetailedApiRequestError && e.status == 404) {
        // The tracker was deleted: forget it, and the next sync finds or
        // makes one again.
        await db.setSetting(SettingKey.sheetId, null);
      }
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
      if (e.status == 404) {
        return AppConfig.isShare
            ? 'Your tracker sheet was not found. Sync again to make a new one.'
            : 'Sheet not found. Check the sheet ID in Settings.';
      }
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

    final parsed = await _applyFixes(api, sheetId, parseTransactions(valuesAt(0)));
    final (remote, categorised) = await _categorise(api, sheetId, parsed);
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
        pulled: remote.length,
        pushed: pushedRows.length,
        skipped: skipped.length,
        categorised: categorised);
  }

  /// Reads the Rules tab, applies categories changed in the app, fills in
  /// rows that have no category, and writes both back to the sheet.
  Future<(List<SheetTxn>, int)> _categorise(
      sheets.SheetsApi api, String sheetId, List<SheetTxn> rows) async {
    List<List<Object?>>? ruleRows;
    try {
      final got = await api.spreadsheets.values.get(sheetId, SheetLayout.rules,
          valueRenderOption: 'UNFORMATTED_VALUE');
      ruleRows = got.values ?? const [];
    } on sheets.DetailedApiRequestError catch (e) {
      // 400: no Rules tab yet. Keep the rules saved on this device.
      if (e.status != 400) rethrow;
    }
    var rules = ruleRows == null
        ? decodeRules(await db.getSetting(SettingKey.categoryRules))
        : parseRules(ruleRows);
    final changes = decodeChanges(await db.getSetting(SettingKey.categoryChanges));

    // Categories picked in the app win over everything else.
    final edits = <int, String>{};
    for (final c in changes) {
      for (final t in rows) {
        final match = t.base == c.base ||
            (c.applyToPayee &&
                c.payee.isNotEmpty &&
                directionOf(t.debit, t.credit) == c.direction &&
                samePayee(c.payee, t.description));
        if (match) edits[t.row] = c.category;
      }
      if (c.applyToPayee && c.payee.isNotEmpty) rules = mergeRule(rules, c.rule);
    }

    final cat = Categoriser(rules);
    if (!cat.isEmpty) {
      for (final t in rows) {
        if (edits.containsKey(t.row) || !isUncategorized(t.category)) continue;
        final c = cat.categorise(description: t.description, debit: t.debit, credit: t.credit);
        if (c != null) edits[t.row] = c;
      }
    }
    edits.removeWhere((row, c) => rows.any((t) => t.row == row && t.category == c));

    final writes = <sheets.ValueRange>[
      for (final e in edits.entries)
        sheets.ValueRange(range: SheetLayout.categoryCell(e.key), values: [
          [e.value]
        ]),
    ];
    if (ruleRows != null && ruleRows.isNotEmpty) {
      final cols = RuleColumns(ruleRows.first);
      final append = <List<Object?>>[];
      for (final c in changes) {
        if (!c.applyToPayee || c.payee.isEmpty) continue;
        final existing = rules.where((r) =>
            r.type == RuleType.payee && r.key == keyOf(c.payee) && r.direction == c.direction && r.row != null);
        if (existing.isNotEmpty) {
          writes.addAll([
            for (final u in cols.updates(existing.first.row!, c.category))
              sheets.ValueRange(range: u.range, values: [
                [u.value]
              ]),
          ]);
        } else {
          final seen = rows.where((t) => samePayee(c.payee, t.description)).length;
          append.add(cols.newRow(c.rule, shortForms(c.payee), seen));
        }
      }
      if (append.isNotEmpty) {
        await api.spreadsheets.values.append(
          sheets.ValueRange(values: append),
          sheetId,
          SheetLayout.rulesAppend,
          valueInputOption: 'RAW',
          insertDataOption: 'INSERT_ROWS',
        );
      }
    }
    if (writes.isNotEmpty) {
      await api.spreadsheets.values.batchUpdate(
        sheets.BatchUpdateValuesRequest(valueInputOption: 'RAW', data: writes),
        sheetId,
      );
    }

    await db.setSetting(SettingKey.categoryRules, encodeRules(rules));
    // Keep changes made while this sync ran.
    final now = decodeChanges(await db.getSetting(SettingKey.categoryChanges));
    final done = changes.map((c) => encodeChanges([c])).toSet();
    await db.setSetting(SettingKey.categoryChanges,
        encodeChanges([for (final c in now) if (!done.contains(encodeChanges([c]))) c]));

    return ([for (final t in rows) edits.containsKey(t.row) ? t.withCategory(edits[t.row]!) : t], edits.length);
  }

  /// Rewrites rows imported from a PDF statement with the fuller narration
  /// from an Excel copy of the same statement.
  Future<List<SheetTxn>> _applyFixes(sheets.SheetsApi api, String sheetId, List<SheetTxn> rows) async {
    final fixes = decodeFixes(await db.getSetting(SettingKey.statementFixes));
    if (fixes.isEmpty) return rows;
    final out = [...rows];
    final writes = <sheets.ValueRange>[];
    for (final f in fixes) {
      final i = out.indexWhere((t) => t.base == f.base);
      if (i < 0) continue;
      final t = out[i];
      final r = t.row + 2;
      writes.add(sheets.ValueRange(range: 'Transactions!C$r', values: [
        [f.description]
      ]));
      if (f.balanceAfter != null) {
        writes.add(sheets.ValueRange(range: 'Transactions!G$r', values: [
          [f.balanceAfter]
        ]));
      }
      writes.add(sheets.ValueRange(range: 'Transactions!H$r', values: [
        [f.source]
      ]));
      out[i] = t.withText(description: f.description, balanceAfter: f.balanceAfter ?? t.balanceAfter, source: f.source);
    }
    if (writes.isNotEmpty) {
      await api.spreadsheets.values.batchUpdate(
        sheets.BatchUpdateValuesRequest(valueInputOption: 'RAW', data: writes),
        sheetId,
      );
    }
    // Rows not found are dropped: the sheet no longer has them as they were.
    final now = decodeFixes(await db.getSetting(SettingKey.statementFixes));
    final done = fixes.map((f) => f.base).toSet();
    await db.setSetting(SettingKey.statementFixes, encodeFixes([for (final f in now) if (!done.contains(f.base)) f]));
    return out;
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
