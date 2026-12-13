import 'package:intl/intl.dart';
import '../logic/rules.dart';

// Pure helpers for turning sheet cells into typed values. Kept free of
// Flutter and database imports so they can be unit-tested directly.

final DateTime _sheetsEpoch = DateTime.utc(1899, 12, 30);
final DateFormat _ddMmmYyyy = DateFormat('dd-MMM-yyyy', 'en_US');
final DateFormat _isoDate = DateFormat('yyyy-MM-dd');

/// Normalises any date-ish value to a local midnight [DateTime].
DateTime? parseSheetDate(Object? v) {
  if (v == null) return null;
  if (v is num) {
    final d = _sheetsEpoch.add(Duration(days: v.floor()));
    return DateTime(d.year, d.month, d.day);
  }
  final s = v.toString().trim();
  if (s.isEmpty) return null;
  final serial = num.tryParse(s);
  if (serial != null) return parseSheetDate(serial);
  for (final f in <DateFormat>[_isoDate, _ddMmmYyyy]) {
    try {
      final d = f.parseStrict(s);
      return DateTime(d.year, d.month, d.day);
    } on FormatException {
      // try next
    }
  }
  final slash = RegExp(r'^(\d{1,2})/(\d{1,2})/(\d{4})$').firstMatch(s);
  if (slash != null) {
    // Indian locale: day/month/year.
    return DateTime(int.parse(slash[3]!), int.parse(slash[2]!),
        int.parse(slash[1]!));
  }
  return null;
}

/// Parses `₹1,234.50`, `1234.5`, `-`, `(200)` and plain numbers.
double? parseAmount(Object? v) {
  if (v == null) return null;
  if (v is num) return v.toDouble();
  var s = v.toString().trim();
  if (s.isEmpty || s == '-' || s == '—') return null;
  var negative = false;
  if (s.startsWith('(') && s.endsWith(')')) {
    negative = true;
    s = s.substring(1, s.length - 1);
  }
  s = s.replaceAll(RegExp(r'[₹,\s]|Rs\.?|INR', caseSensitive: false), '');
  final n = double.tryParse(s);
  if (n == null) return null;
  return negative ? -n : n;
}

bool parseBool(Object? v) {
  if (v is bool) return v;
  final s = v?.toString().trim().toLowerCase() ?? '';
  return s == 'yes' || s == 'true' || s == 'y' || s == '1';
}

String formatSheetDate(DateTime d) => _isoDate.format(d);

String _normDesc(String s) =>
    s.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), ' ').trim();

/// The dedupe key the nightly routine and the app share:
/// date + account + signed amount + normalised description.
String baseKey({
  required DateTime date,
  required String account,
  required double debit,
  required double credit,
  required String description,
}) {
  final amount = (credit - debit).toStringAsFixed(2);
  return '${_isoDate.format(date)}|${account.trim().toLowerCase()}|$amount|'
      '${_normDesc(description)}';
}

/// One row of the Transactions tab.
class SheetTxn {
  SheetTxn({
    required this.date,
    required this.account,
    required this.description,
    required this.category,
    required this.debit,
    required this.credit,
    required this.balanceAfter,
    required this.source,
    required this.inferred,
    required this.row,
  });

  final DateTime date;
  final String account;
  final String description;
  final String category;
  final double debit;
  final double credit;
  final double? balanceAfter;
  final String source;
  final bool inferred;

  /// 0-based position among data rows; keeps same-day order stable.
  final int row;

  SheetTxn withCategory(String c) => SheetTxn(
        date: date,
        account: account,
        description: description,
        category: c,
        debit: debit,
        credit: credit,
        balanceAfter: balanceAfter,
        source: source,
        inferred: inferred,
        row: row,
      );

  SheetTxn withText({required String description, double? balanceAfter, required String source}) => SheetTxn(
        date: date,
        account: account,
        description: description,
        category: category,
        debit: debit,
        credit: credit,
        balanceAfter: balanceAfter,
        source: source,
        inferred: inferred,
        row: row,
      );

  String get base => baseKey(
        date: date,
        account: account,
        debit: debit,
        credit: credit,
        description: description,
      );

  List<Object?> toSheetRow() => <Object?>[
        formatSheetDate(date),
        account,
        description,
        category,
        debit == 0 ? '' : debit,
        credit == 0 ? '' : credit,
        balanceAfter ?? '',
        source,
        inferred ? 'Yes' : '',
      ];
}

/// Parses the Transactions tab. Rows without a date or account are skipped.
List<SheetTxn> parseTransactions(List<List<Object?>> rows) {
  final out = <SheetTxn>[];
  for (var i = 0; i < rows.length; i++) {
    final r = rows[i];
    Object? cell(int c) => c < r.length ? r[c] : null;
    final date = parseSheetDate(cell(0));
    final account = cell(1)?.toString().trim() ?? '';
    if (date == null || account.isEmpty) continue;
    out.add(SheetTxn(
      date: date,
      account: account,
      description: cell(2)?.toString().trim() ?? '',
      category: isUncategorized(cell(3)?.toString() ?? '')
          ? uncategorized
          : cell(3).toString().trim(),
      debit: (parseAmount(cell(4)) ?? 0).abs(),
      credit: (parseAmount(cell(5)) ?? 0).abs(),
      balanceAfter: parseAmount(cell(6)),
      source: cell(7)?.toString().trim() ?? '',
      inferred: parseBool(cell(8)),
      row: i,
    ));
  }
  return out;
}

/// Assigns a unique key per row: the base key plus its occurrence number,
/// so two genuinely identical transactions on one day both survive.
List<String> uniqueKeys(Iterable<String> bases) {
  final seen = <String, int>{};
  return [
    for (final b in bases) '$b#${seen.update(b, (n) => n + 1, ifAbsent: () => 0)}',
  ];
}

/// One row of the EMI tab (columns A to P).
class SheetLoan {
  SheetLoan({
    required this.name,
    required this.lender,
    required this.principal,
    required this.emi,
    required this.tenure,
    required this.paid,
    required this.amountPaid,
    required this.amountLeft,
    required this.status,
    required this.nextDue,
  });

  final String name;
  final String lender;
  final double principal;
  final double emi;
  final int tenure;
  final int paid;
  final double amountPaid;
  final double amountLeft;
  final String status;
  final DateTime? nextDue;
}

List<SheetLoan> parseLoans(List<List<Object?>> rows) {
  final out = <SheetLoan>[];
  for (final r in rows) {
    Object? cell(int c) => c < r.length ? r[c] : null;
    final name = cell(0)?.toString().trim() ?? '';
    final emi = parseAmount(cell(3));
    if (name.isEmpty || emi == null) continue;
    final tenure = parseAmount(cell(4))?.round() ?? 0;
    final paid = parseAmount(cell(9))?.round() ?? 0;
    out.add(SheetLoan(
      name: name,
      lender: cell(1)?.toString().trim() ?? '',
      principal: parseAmount(cell(2)) ?? emi * tenure,
      emi: emi,
      tenure: tenure,
      paid: paid,
      amountPaid: parseAmount(cell(10)) ?? emi * paid,
      amountLeft: parseAmount(cell(13)) ?? emi * (tenure - paid).clamp(0, tenure),
      status: cell(11)?.toString().trim() ?? '',
      nextDue: parseSheetDate(cell(14)),
    ));
  }
  return out;
}
