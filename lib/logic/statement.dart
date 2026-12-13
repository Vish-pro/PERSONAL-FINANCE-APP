import 'dart:convert';

import 'package:intl/intl.dart';

import '../data/sheet_parse.dart' show parseAmount, parseSheetDate;
import 'rules.dart';

/// Turns a bank statement table (from Excel, CSV or a PDF) into entries the
/// app can add, and works out which of them are already there.
///
/// Pure Dart: no Flutter or database, so it is unit-tested directly.

/// Where each field sits in the statement's columns.
class ColumnMap {
  const ColumnMap({
    required this.date,
    required this.narration,
    this.debit,
    this.credit,
    this.amount,
    this.drCr,
    this.balance,
    this.ref,
  });

  final int date;
  final int narration;
  final int? debit;
  final int? credit;

  /// One signed amount column, or an amount with a separate Dr/Cr column.
  final int? amount;
  final int? drCr;
  final int? balance;
  final int? ref;

  bool get hasAmounts => (debit != null || credit != null) || amount != null;

  ColumnMap copyWith({
    int? date,
    int? narration,
    int? Function()? debit,
    int? Function()? credit,
    int? Function()? amount,
    int? Function()? drCr,
    int? Function()? balance,
    int? Function()? ref,
  }) => ColumnMap(
    date: date ?? this.date,
    narration: narration ?? this.narration,
    debit: debit != null ? debit() : this.debit,
    credit: credit != null ? credit() : this.credit,
    amount: amount != null ? amount() : this.amount,
    drCr: drCr != null ? drCr() : this.drCr,
    balance: balance != null ? balance() : this.balance,
    ref: ref != null ? ref() : this.ref,
  );
}

/// One line of a statement, cleaned up.
class StatementEntry {
  const StatementEntry({
    required this.date,
    required this.description,
    required this.debit,
    required this.credit,
    this.balance,
    this.ref,
    this.raw = '',
  });

  final DateTime date;

  /// "UPI · NAME (note)" style, like the rows the mail update writes.
  final String description;
  final double debit;
  final double credit;
  final double? balance;

  /// UPI or bank reference number, when the statement shows one.
  final String? ref;

  /// The narration as the bank printed it.
  final String raw;

  RuleDirection get direction => directionOf(debit, credit);
  double get amount => debit > 0 ? debit : credit;
}

class ParsedStatement {
  const ParsedStatement({
    required this.entries,
    required this.header,
    required this.headerRow,
    this.map,
    this.bank,
    this.accountLast4,
    this.skippedLines = 0,
  });

  final List<StatementEntry> entries;

  /// The header cells found (empty when none was found).
  final List<String> header;
  final int headerRow;
  final ColumnMap? map;
  final String? bank;
  final String? accountLast4;

  /// Lines under the header that had no date or no amount (totals, notes).
  final int skippedLines;

  bool get needsMapping => map == null || !map!.hasAmounts;
}

String _cellText(Object? v) => v == null ? '' : v.toString().replaceAll(RegExp(r'\s+'), ' ').trim();

String _norm(Object? v) => _cellText(v).toLowerCase().replaceAll(RegExp(r'[^a-z/ ]'), '').trim();

bool _has(String h, List<String> words) => words.any(h.contains);

/// Finds the columns from a header row, or null when it doesn't look like one.
ColumnMap? detectColumns(List<Object?> header) {
  int? date, valueDate, narration, debit, credit, amount, drCr, balance, ref;
  for (var i = 0; i < header.length; i++) {
    final h = _norm(header[i]);
    if (h.isEmpty) continue;
    if (_has(h, ['value dt', 'value date'])) {
      valueDate ??= i;
    } else if (date == null &&
        (h == 'date' || _has(h, ['txn date', 'tran date', 'transaction date', 'post date', 'posting date']))) {
      date = i;
    } else if (narration == null &&
        _has(h, ['narration', 'description', 'particular', 'details', 'remark', 'transaction remarks'])) {
      narration = i;
    } else if (_has(h, ['balance'])) {
      balance ??= i;
    } else if (_has(h, ['withdrawal', 'debit', 'paid out', 'dr amount'])) {
      debit ??= i;
    } else if (_has(h, ['deposit', 'credit', 'paid in', 'cr amount'])) {
      credit ??= i;
    } else if (h == 'dr/cr' || h == 'cr/dr' || h == 'drcr' || h == 'type' || h == 'dr / cr') {
      drCr ??= i;
    } else if (_has(h, ['amount'])) {
      amount ??= i;
    } else if (_has(h, ['ref', 'chq', 'cheque', 'utr'])) {
      ref ??= i;
    }
  }
  date ??= valueDate;
  if (date == null || narration == null) return null;
  if (debit == null && credit == null && amount == null) return null;
  return ColumnMap(
    date: date,
    narration: narration,
    debit: debit,
    credit: credit,
    amount: (debit == null && credit == null) ? amount : null,
    drCr: drCr,
    balance: balance,
    ref: ref,
  );
}

const _banks = <String, String>{
  'hdfc': 'HDFC',
  'state bank of india': 'SBI',
  'sbi': 'SBI',
  'icici': 'ICICI',
  'axis bank': 'Axis',
  'kotak': 'Kotak',
  'canara': 'Canara',
  'bank of baroda': 'BoB',
  'punjab national': 'PNB',
  'union bank': 'Union',
  'yes bank': 'Yes Bank',
  'idfc': 'IDFC First',
  'indusind': 'IndusInd',
  'federal bank': 'Federal',
  'karnataka bank': 'Karnataka Bank',
};

/// Bank name from the text above the header, if one is printed there.
String? detectBank(List<List<Object?>> table, int headerRow) {
  final text = [
    for (final r in table.take(headerRow < 0 ? 30 : headerRow + 1))
      for (final c in r) _cellText(c).toLowerCase(),
  ].join(' ');
  for (final e in _banks.entries) {
    if (RegExp('\\b${RegExp.escape(e.key)}\\b').hasMatch(text)) return e.value;
  }
  return null;
}

/// Last 4 digits of the account number printed above the header.
String? detectAccountLast4(List<List<Object?>> table, int headerRow) {
  final lines = [
    for (final r in table.take(headerRow < 0 ? 30 : headerRow + 1))
      r.map(_cellText).where((s) => s.isNotEmpty).join(' '),
  ];
  final label = RegExp(
    r'(a/c|account|acct)\s*(no|number|#)?\.?\s*:?\s*([x*\d][x*\d\s-]{5,24}\d)',
    caseSensitive: false,
  );
  for (final l in lines) {
    final m = label.firstMatch(l);
    if (m != null) {
      final digits = m[3]!.replaceAll(RegExp(r'[^0-9]'), '');
      if (digits.length >= 4) return digits.substring(digits.length - 4);
    }
  }
  return null;
}

int _findHeader(List<List<Object?>> table) {
  for (var i = 0; i < table.length && i < 80; i++) {
    if (detectColumns(table[i]) != null) return i;
  }
  return -1;
}

final _dmyText = DateFormat('d MMM yyyy', 'en_US');
final _dmyTextShort = DateFormat('d MMM yy', 'en_US');

/// Statement dates: Excel serials, dd/mm/yy(yy), dd-mm-yy(yy), dd-MMM-yy(yy),
/// "1 Apr 2026" and ISO. Day comes first, as Indian banks print it.
DateTime? parseStatementDate(Object? v) {
  if (v == null) return null;
  if (v is num) return v > 20000 && v < 80000 ? parseSheetDate(v) : null;
  if (v is DateTime) return DateTime(v.year, v.month, v.day);
  var s = _cellText(v);
  if (s.isEmpty) return null;
  // "01/04/2026 10:32:11" → date part only.
  s = s.split(RegExp(r'\s+\d{1,2}:\d{2}')).first.trim();
  final iso = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})').firstMatch(s);
  if (iso != null) return _ymd(int.parse(iso[1]!), int.parse(iso[2]!), int.parse(iso[3]!));
  final num_ = RegExp(r'^(\d{1,2})[/.-](\d{1,2})[/.-](\d{2}|\d{4})$').firstMatch(s);
  if (num_ != null) {
    return _ymd(_year(num_[3]!), int.parse(num_[2]!), int.parse(num_[1]!));
  }
  final mon = RegExp(r'^(\d{1,2})[\s/.-]*([A-Za-z]{3,9})[\s/.,-]*(\d{2}|\d{4})$').firstMatch(s);
  if (mon != null) {
    final m = _month(mon[2]!);
    if (m != null) return _ymd(_year(mon[3]!), m, int.parse(mon[1]!));
  }
  for (final f in [_dmyText, _dmyTextShort]) {
    try {
      final d = f.parseStrict(s);
      return DateTime(d.year, d.month, d.day);
    } on FormatException {
      // next
    }
  }
  return null;
}

int _year(String y) => y.length == 2 ? 2000 + int.parse(y) : int.parse(y);

int? _month(String m) {
  const names = ['jan', 'feb', 'mar', 'apr', 'may', 'jun', 'jul', 'aug', 'sep', 'oct', 'nov', 'dec'];
  final i = names.indexOf(m.toLowerCase().substring(0, 3));
  return i < 0 ? null : i + 1;
}

DateTime? _ymd(int y, int m, int d) {
  if (m < 1 || m > 12 || d < 1 || d > 31 || y < 1990 || y > 2100) return null;
  final dt = DateTime(y, m, d);
  return dt.month == m ? dt : null;
}

/// Amount cell: "1,234.50", "1,234.50 Dr", "-200", "(200)".
({double value, bool? isDebit})? _amountOf(Object? v) {
  if (v == null) return null;
  if (v is num) return (value: v.toDouble(), isDebit: null);
  var s = _cellText(v);
  if (s.isEmpty) return null;
  bool? debit;
  final tag = RegExp(r'\s*\b(dr|cr)\.?$', caseSensitive: false).firstMatch(s);
  if (tag != null) {
    debit = tag[1]!.toLowerCase() == 'dr';
    s = s.substring(0, tag.start);
  }
  final n = parseAmount(s);
  if (n == null) return null;
  return (value: n, isDebit: debit);
}

/// Narration prefixes and the label shown for them.
const _channels = <String, String>{
  'UPI': 'UPI',
  'NEFT': 'NEFT',
  'IMPS': 'IMPS',
  'RTGS': 'RTGS',
  'ATM': 'ATM',
  'ATW': 'ATM',
  'NWD': 'ATM',
  'EAW': 'ATM',
  'POS': 'Card',
  'ACH': 'ACH',
  'NACH': 'NACH',
  'ECS': 'ECS',
  'CHQ': 'Cheque',
  'BIL': 'Bill pay',
};

/// Notes that banks or apps fill in by default and say nothing.
bool _emptyNote(String n) {
  final v = n.toLowerCase().replaceAll(RegExp(r'[^a-z0-9 ]'), '').trim();
  return v.isEmpty ||
      v == 'upi' ||
      v == 'na' ||
      v == 'null' ||
      v.startsWith('payment from') ||
      v.startsWith('paid via') ||
      v.startsWith('sent using') ||
      v.startsWith('pay to') ||
      v == 'payment' ||
      v == 'transfer' ||
      RegExp(r'^\d+$').hasMatch(v);
}

String _describe(String channel, String name, String? note) {
  final n = name.replaceAll(RegExp(r'\s+'), ' ').trim().toUpperCase();
  final base = n.isEmpty ? channel : '$channel · $n';
  return note == null || _emptyNote(note) ? base : '$base (${note.trim().toLowerCase()})';
}

final _upiRef = RegExp(r'^\d{12}$');

/// Cleans a bank narration into "UPI · NAME (note)" and pulls out the
/// UPI reference. Handles HDFC (`UPI-NAME-VPA-IFSC-REF-NOTE`) and SBI
/// (`TO TRANSFER-UPI/DR/REF/NAME/BANK/VPA/NOTE`) shapes; anything else is
/// kept as printed, tidied up.
({String description, String? ref}) cleanNarration(String raw) {
  final s = raw.replaceAll(RegExp(r'\s+'), ' ').trim();
  if (s.isEmpty) return (description: '', ref: null);

  // SBI and several others: .../UPI/DR/123456789012/NAME/BANK/vpa/note
  final slash = s.split('/');
  final u = slash.indexWhere((p) => p.trim().toUpperCase().endsWith('UPI'));
  if (u >= 0 && slash.length >= u + 4) {
    final parts = slash.sublist(u + 1).map((p) => p.trim()).toList();
    var i = 0;
    if (i < parts.length && RegExp(r'^(DR|CR)$', caseSensitive: false).hasMatch(parts[i])) i++;
    if (i < parts.length && _upiRef.hasMatch(parts[i])) {
      final ref = parts[i];
      final name = i + 1 < parts.length ? parts[i + 1] : '';
      final rest = parts.length > i + 2 ? parts.sublist(i + 2) : const <String>[];
      // Skip bank code and VPA; what follows is the note.
      final note = rest.where((p) => !p.contains('@') && !RegExp(r'^[A-Z]{4}\d?[A-Z0-9]*$').hasMatch(p)).join(' ');
      return (description: _describe('UPI', name, note.replaceAll(RegExp(r'-+$'), '')), ref: ref);
    }
  }

  // HDFC: UPI-NAME-VPA-IFSC-REF-NOTE
  final dash = s.split('-');
  if (dash.length >= 3 && dash.first.trim().toUpperCase() == 'UPI') {
    final refAt = dash.indexWhere((p) => _upiRef.hasMatch(p.trim()));
    final name = dash[1];
    final note = refAt >= 0 && refAt + 1 < dash.length ? dash.sublist(refAt + 1).join(' ') : null;
    return (description: _describe('UPI', name, note), ref: refAt >= 0 ? dash[refAt].trim() : null);
  }

  // NEFT/IMPS/ATM/POS and the rest: channel · what follows.
  final m = RegExp(r'^([A-Z]{2,5})\b[\s/:-]*(DR|CR)?[\s/:-]*(.*)$').firstMatch(s.toUpperCase());
  String? ref;
  final twelve = RegExp(r'\b\d{12}\b').firstMatch(s);
  if (twelve != null) ref = twelve[0];
  if (m != null && _channels.containsKey(m[1])) {
    var rest = s.substring(s.length - m[3]!.length);
    // Drop reference numbers, masked card numbers and codes like DEMO0000123.
    rest = rest
        .split(RegExp(r'[/\-\s]+'))
        .where((w) => w.isNotEmpty && !RegExp(r'\d{5,}|X{3,}', caseSensitive: false).hasMatch(w))
        .join(' ');
    return (description: _describe(_channels[m[1]]!, rest, null), ref: ref);
  }
  return (description: s, ref: ref);
}

String? _cleanRef(Object? v) {
  final s = _cellText(v).replaceAll(RegExp(r'\s'), '');
  if (s.length < 6 || RegExp(r'^0+$').hasMatch(s) || !RegExp(r'\d').hasMatch(s)) return null;
  if (s.length > 30 || RegExp(r'[^A-Za-z0-9]').hasMatch(s)) return null;
  return s;
}

/// Reads a statement table. Pass [map] (and [headerRow]) to override what
/// was detected, from the column-picking screen.
ParsedStatement parseStatement(List<List<Object?>> table, {ColumnMap? map, int? headerRow}) {
  final h = headerRow ?? _findHeader(table);
  final cols = map ?? (h >= 0 ? detectColumns(table[h]) : null);
  final header = h >= 0 ? table[h].map(_cellText).toList() : const <String>[];
  final bank = detectBank(table, h);
  final last4 = detectAccountLast4(table, h);
  if (cols == null || !cols.hasAmounts) {
    return ParsedStatement(entries: const [], header: header, headerRow: h, map: cols, bank: bank, accountLast4: last4);
  }
  Object? at(List<Object?> r, int? i) => i != null && i < r.length ? r[i] : null;

  final out = <StatementEntry>[];
  var skipped = 0;
  for (var i = h + 1; i < table.length; i++) {
    final r = table[i];
    final date = parseStatementDate(at(r, cols.date));
    if (date == null) {
      if (r.any((c) => _cellText(c).isNotEmpty)) skipped++;
      continue;
    }
    double debit = 0, credit = 0;
    if (cols.amount != null) {
      final a = _amountOf(at(r, cols.amount));
      if (a == null) {
        skipped++;
        continue;
      }
      final tag = _norm(at(r, cols.drCr));
      final isDebit =
          a.isDebit ??
          (tag.startsWith('d')
              ? true
              : tag.startsWith('c')
              ? false
              : a.value < 0);
      (isDebit ? debit = a.value.abs() : credit = a.value.abs());
    } else {
      final d = _amountOf(at(r, cols.debit));
      final c = _amountOf(at(r, cols.credit));
      debit = d?.value.abs() ?? 0;
      credit = c?.value.abs() ?? 0;
      // Some layouts put "1,000.00 Cr" in a single column picked as debit.
      if (cols.credit == null && d?.isDebit == false) {
        credit = debit;
        debit = 0;
      }
    }
    if (debit == 0 && credit == 0) {
      skipped++;
      continue;
    }
    if (debit > 0 && credit > 0) {
      // A reversal on one line: keep the net.
      final net = credit - debit;
      debit = net < 0 ? -net : 0;
      credit = net > 0 ? net : 0;
      if (net == 0) {
        skipped++;
        continue;
      }
    }
    final raw = _cellText(at(r, cols.narration));
    final cleaned = cleanNarration(raw);
    out.add(
      StatementEntry(
        date: date,
        description: cleaned.description.isEmpty ? 'Statement entry' : cleaned.description,
        debit: _round(debit),
        credit: _round(credit),
        balance: _amountOf(at(r, cols.balance))?.value,
        ref: cleaned.ref ?? _cleanRef(at(r, cols.ref)),
        raw: raw,
      ),
    );
  }
  return ParsedStatement(
    entries: out,
    header: header,
    headerRow: h,
    map: cols,
    bank: bank,
    accountLast4: last4,
    skippedLines: skipped,
  );
}

double _round(double v) => (v * 100).roundToDouble() / 100;

// ---------------------------------------------------------------------------
// Duplicates

/// A transaction already in the app, as dedupe sees it.
class KnownTxn {
  const KnownTxn({
    required this.id,
    required this.date,
    required this.account,
    required this.description,
    required this.debit,
    required this.credit,
    this.source = '',
  });

  final Object id;
  final DateTime date;
  final String account;
  final String description;
  final double debit;
  final double credit;
  final String source;

  String? get ref => refFromSource(source);
}

enum MatchKind {
  /// Not in the app yet.
  fresh,

  /// Same reference number, or same day, amount and payee.
  duplicate,

  /// Same amount a day apart, or same day and amount with another payee.
  /// Shown for a decision, not added unless ticked.
  maybe,
}

class ImportCandidate {
  ImportCandidate(this.entry, this.kind, {this.match, this.replaces});

  final StatementEntry entry;
  final MatchKind kind;

  /// The entry already in the app that this one looks like.
  final KnownTxn? match;

  /// Set when this Excel line should replace a line taken from a PDF of the
  /// same statement (Excel narrations are complete; PDF ones can be cut).
  final KnownTxn? replaces;

  late bool selected = kind == MatchKind.fresh;
}

/// How a statement file was read, written into the Source column so later
/// imports know which version wins.
enum StatementFormat { excel, pdf }

String sourceLabel({String? bank, required StatementFormat format, String? ref}) {
  final b = bank == null || bank.isEmpty ? '' : '$bank ';
  final f = format == StatementFormat.pdf ? 'PDF' : 'Excel';
  return '${b}statement ($f)${ref == null ? '' : ' · ref $ref'}';
}

String? refFromSource(String source) => RegExp(r'\bref (\w{6,})').firstMatch(source)?[1];

bool isPdfImport(String source) => source.contains('statement (PDF)');

String _payeeKey(String description) => keyOf(payeeOf(description));

bool _payeesMatch(String a, String b) {
  final ka = _payeeKey(a), kb = _payeeKey(b);
  if (ka.isEmpty || kb.isEmpty) return ka == kb;
  return payeeScore(ka, kb, minPrefix: 5) > 0;
}

bool _sameMoney(StatementEntry e, KnownTxn t) =>
    (e.debit - t.debit).abs() < 0.005 && (e.credit - t.credit).abs() < 0.005;

bool _sameDay(DateTime a, DateTime b) => a.year == b.year && a.month == b.month && a.day == b.day;

/// Sorts each statement line into new, duplicate or maybe-duplicate against
/// what [known] already holds for [account].
///
/// - A matching UPI or bank reference is a duplicate.
/// - Otherwise the same day, amount, direction and payee is a duplicate.
///   Each known entry is used up by one match, so two real ₹20 teas on the
///   same day both get added when only one was there before.
/// - The same amount and direction a day apart, or on the same day with a
///   different payee, is flagged as maybe.
/// - When an Excel line matches one that came from a PDF, it is marked to
///   replace it, since Excel keeps the full narration.
List<ImportCandidate> classify(
  List<StatementEntry> entries, {
  required String account,
  required Iterable<KnownTxn> known,
  required StatementFormat format,
}) {
  final acct = account.trim().toLowerCase();
  final pool = [
    for (final t in known)
      if (t.account.trim().toLowerCase() == acct) t,
  ];
  final used = <int>{};
  final byRef = <String, List<int>>{};
  for (var i = 0; i < pool.length; i++) {
    final r = pool[i].ref;
    if (r != null) (byRef[r] ??= []).add(i);
  }

  ImportCandidate dup(StatementEntry e, int i) {
    used.add(i);
    final t = pool[i];
    final replace = format == StatementFormat.excel && isPdfImport(t.source);
    return ImportCandidate(e, MatchKind.duplicate, match: t, replaces: replace ? t : null);
  }

  final result = List<ImportCandidate?>.filled(entries.length, null);

  // Pass 1: references, then exact matches, so a near-match never takes a
  // known entry that a later exact match needs.
  for (var k = 0; k < entries.length; k++) {
    final e = entries[k];
    final ref = e.ref;
    if (ref == null) continue;
    final hit = byRef[ref]?.where((i) => !used.contains(i) && pool[i].debit > 0 == e.debit > 0).firstOrNull;
    if (hit != null) result[k] = dup(e, hit);
  }
  for (var k = 0; k < entries.length; k++) {
    if (result[k] != null) continue;
    final e = entries[k];
    for (var i = 0; i < pool.length; i++) {
      if (used.contains(i)) continue;
      final t = pool[i];
      // A known line with a different reference is a different payment.
      if (e.ref != null && t.ref != null && e.ref != t.ref) continue;
      if (_sameDay(e.date, t.date) && _sameMoney(e, t) && _payeesMatch(e.description, t.description)) {
        result[k] = dup(e, i);
        break;
      }
    }
  }
  // Pass 2: near-matches.
  for (var k = 0; k < entries.length; k++) {
    if (result[k] != null) continue;
    final e = entries[k];
    KnownTxn? near;
    for (var i = 0; i < pool.length; i++) {
      if (used.contains(i)) continue;
      final t = pool[i];
      if (e.ref != null && t.ref != null && e.ref != t.ref) continue;
      final days = e.date.difference(t.date).inHours.abs() / 24;
      if (_sameMoney(e, t) && days <= 1.01) {
        near = t;
        break;
      }
    }
    result[k] = ImportCandidate(e, near == null ? MatchKind.fresh : MatchKind.maybe, match: near);
  }
  return result.cast<ImportCandidate>();
}

/// Picks the app account a statement belongs to: one whose name ends in the
/// statement's last 4 digits, else one naming the same bank.
String? guessAccount(Iterable<String> accounts, {String? bank, String? last4}) {
  final list = accounts.toList();
  if (last4 != null) {
    for (final a in list) {
      if (a.replaceAll(RegExp(r'[^0-9]'), '').endsWith(last4)) return a;
    }
  }
  if (bank != null) {
    final b = bank.toLowerCase();
    final hits = list.where((a) => a.toLowerCase().contains(b)).toList();
    if (hits.length == 1) return hits.first;
  }
  return null;
}

/// Name for a new account: "HDFC 1234", "HDFC", or "Bank 1234".
String suggestAccountName({String? bank, String? last4}) {
  final b = bank ?? 'Bank';
  return last4 == null ? b : '$b $last4';
}

/// A sheet row to rewrite because a fuller copy of the same statement line
/// came in (Excel after PDF). Applied by the next sync.
class StatementFix {
  const StatementFix({required this.base, required this.description, this.balanceAfter, required this.source});

  /// The row's dedupe key before the fix.
  final String base;
  final String description;
  final double? balanceAfter;
  final String source;

  Map<String, Object?> toJson() => {'b': base, 'd': description, 'bal': balanceAfter, 's': source};

  static StatementFix fromJson(Map<String, Object?> j) => StatementFix(
    base: j['b']! as String,
    description: j['d']! as String,
    balanceAfter: (j['bal'] as num?)?.toDouble(),
    source: (j['s'] as String?) ?? '',
  );
}

String encodeFixes(List<StatementFix> fixes) => jsonEncode([for (final f in fixes) f.toJson()]);

List<StatementFix> decodeFixes(String? raw) {
  if (raw == null || raw.isEmpty) return const [];
  try {
    return [
      for (final j in jsonDecode(raw) as List<Object?>) StatementFix.fromJson((j! as Map).cast<String, Object?>()),
    ];
  } on Object {
    return const [];
  }
}
