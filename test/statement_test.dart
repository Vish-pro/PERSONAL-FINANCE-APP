import 'dart:convert';
import 'dart:io';

import 'package:finance_app/data/tracker_sheet.dart';
import 'package:finance_app/import/pdf_table.dart';
import 'package:finance_app/import/table_reader.dart';
import 'package:finance_app/logic/rules.dart';
import 'package:finance_app/logic/statement.dart';
import 'package:flutter_test/flutter_test.dart';

// Every statement here is made up; see test/fixtures/statements/README.md.

List<List<Object?>> fixture(String name) => readTable(File('test/fixtures/statements/$name').readAsBytesSync());

List<List<String>> pdfFixture() {
  final raw = jsonDecode(File('test/fixtures/statements/hdfc_sample_pdf_words.json').readAsStringSync()) as List;
  return pdfWordsToTable([
    for (final w in raw.cast<List<Object?>>())
      PdfWord(
        w[0]! as String,
        (w[1]! as num).toDouble(),
        (w[2]! as num).toDouble(),
        (w[3]! as num).toDouble(),
        (w[4]! as num).toDouble(),
        page: w[5]! as int,
      ),
  ]);
}

StatementEntry entry(int day, String desc, {double debit = 0, double credit = 0, String? ref, int month = 4}) =>
    StatementEntry(date: DateTime(2026, month, day), description: desc, debit: debit, credit: credit, ref: ref);

KnownTxn known(
  Object id,
  int day,
  String desc, {
  double debit = 0,
  double credit = 0,
  String account = 'HDFC 0000',
  String source = 'Alert email',
}) => KnownTxn(
  id: id,
  date: DateTime(2026, 4, day),
  account: account,
  description: desc,
  debit: debit,
  credit: credit,
  source: source,
);

void main() {
  group('reading statements', () {
    final expected = [
      ('2026-04-01', 'UPI · TEST CAFE (lunch)', 250.0, 0.0, 10750.0, '600000000001'),
      ('2026-04-02', 'UPI · SAMPLE PERSON', 0.0, 1000.0, 11750.0, '600000000002'),
      ('2026-04-02', 'UPI · TEST CAFE (tea)', 20.0, 0.0, 11730.0, '600000000003'),
      ('2026-04-02', 'UPI · TEST CAFE (tea)', 20.0, 0.0, 11710.0, '600000000004'),
      ('2026-04-05', 'NEFT · DEMO EMPLOYER PVT LTD SALARY APRIL', 0.0, 50000.0, 61710.0, 'DEMO0000123'),
      ('2026-04-07', 'ATM · S1ANDA01 BENGALURU', 2000.0, 0.0, 59710.0, null),
      ('2026-04-10', 'UPI · FAKE MART (groceries)', 845.5, 0.0, 58864.5, '600000000005'),
    ];

    void check(ParsedStatement p) {
      expect(p.bank, 'HDFC');
      expect(p.accountLast4, '0000');
      expect(p.entries, hasLength(expected.length));
      for (var i = 0; i < expected.length; i++) {
        final (date, desc, dr, cr, bal, ref) = expected[i];
        final e = p.entries[i];
        expect(e.date.toIso8601String().substring(0, 10), date);
        expect(e.description, desc);
        expect((e.debit, e.credit, e.balance), (dr, cr, bal));
        if (ref != null) expect(e.ref, ref);
      }
    }

    test('HDFC layout from CSV, xlsx and xls reads the same', () {
      for (final f in ['hdfc_sample.csv', 'hdfc_sample.xlsx', 'hdfc_sample.xls']) {
        check(parseStatement(fixture(f)));
      }
    });

    test('HDFC layout from a PDF: wrapped narrations are joined', () {
      check(parseStatement(pdfFixture()));
    });

    test('SBI layout', () {
      for (final f in ['sbi_sample.csv', 'sbi_sample.xlsx']) {
        final p = parseStatement(fixture(f));
        expect(p.bank, 'SBI');
        expect(p.accountLast4, '8888');
        expect(p.entries.map((e) => e.description), [
          'UPI · TEST CAF (dinner)',
          'UPI · SAMPLE P (rent share)',
          'UPI · FAKE PHA (medicine)',
        ]);
        expect(p.entries.map((e) => e.ref), ['600000000011', '600000000012', '600000000013']);
        expect(p.entries[1].credit, 5000);
      }
    });

    test('amount with Dr/Cr in its own column or in the cell', () {
      final p = parseStatement([
        ['Date', 'Description', 'Amount', 'Dr/Cr', 'Balance'],
        ['01-Apr-2026', 'UPI/DR/600000000021/TEST SHOP/HDFC/x@ok/snacks', '120.00', 'DR', '880.00'],
        ['2026-04-02', 'Interest', '5.00', 'CR', '885.00'],
      ]);
      expect(p.entries.map((e) => (e.debit, e.credit)), [(120.0, 0.0), (0.0, 5.0)]);
      final q = parseStatement([
        ['Txn Date', 'Particulars', 'Amount'],
        ['03/04/2026', 'Cash deposit', '1,000.00 Cr'],
        ['04/04/2026', 'Cheque', '200.00 Dr'],
        ['05/04/2026', 'Refund', '-30'],
      ]);
      expect(q.entries.map((e) => (e.debit, e.credit)), [(0.0, 1000.0), (200.0, 0.0), (30.0, 0.0)]);
    });

    test('unknown layout asks for columns; a manual map reads it', () {
      final table = <List<Object?>>[
        ['When', 'What', 'Out', 'In'],
        ['01/04/2026', 'Something', '10', ''],
      ];
      final p = parseStatement(table);
      expect(p.needsMapping, isTrue);
      final m = parseStatement(table, headerRow: 0, map: const ColumnMap(date: 0, narration: 1, debit: 2, credit: 3));
      expect(m.entries.single.debit, 10);
    });

    test('dates', () {
      DateTime d(int y, int m, int day) => DateTime(y, m, day);
      expect(parseStatementDate('01/04/26'), d(2026, 4, 1));
      expect(parseStatementDate('1-4-2026'), d(2026, 4, 1));
      expect(parseStatementDate('01-Apr-26'), d(2026, 4, 1));
      expect(parseStatementDate('1 Apr 2026'), d(2026, 4, 1));
      expect(parseStatementDate('2026-04-01'), d(2026, 4, 1));
      expect(parseStatementDate('01/04/2026 10:32:11'), d(2026, 4, 1));
      expect(parseStatementDate(46113), d(2026, 4, 1));
      expect(parseStatementDate('31/02/2026'), isNull);
      expect(parseStatementDate('Opening Balance'), isNull);
    });

    test('narrations', () {
      expect(cleanNarration('UPI-TEST NAME-x@ybl-SBIN0000001-600000000031-UPI').description, 'UPI · TEST NAME');
      final s = cleanNarration('TO TRANSFER-UPI/DR/600000000032/TEST NA/SBIN/x@ok/petrol--');
      expect(s.description, 'UPI · TEST NA (petrol)');
      expect(s.ref, '600000000032');
      expect(cleanNarration('POS 512345XXXXXX1234 DEMO STORE').description, 'Card · DEMO STORE');
      expect(cleanNarration('Some other text').description, 'Some other text');
    });
  });

  group('duplicates', () {
    test('a reference number already in the app is a duplicate', () {
      final r = classify(
        [entry(1, 'UPI · TEST CAFE (lunch)', debit: 250, ref: '600000000001')],
        account: 'HDFC 0000',
        known: [known(1, 1, 'UPI · SOMETHING ELSE', debit: 250, source: 'HDFC statement (PDF) · ref 600000000001')],
        format: StatementFormat.pdf,
      );
      expect(r.single.kind, MatchKind.duplicate);
      expect(r.single.selected, isFalse);
    });

    test('the same statement twice adds nothing; mail rows without refs match by payee', () {
      final p = parseStatement(fixture('hdfc_sample.csv'));
      final already = [
        for (final (i, e) in p.entries.indexed)
          KnownTxn(
            id: i,
            date: e.date,
            account: 'HDFC 0000',
            description: e.description.replaceAll(RegExp(r' \(.*\)$'), ''), // as the mail update writes it
            debit: e.debit,
            credit: e.credit,
          ),
      ];
      final r = classify(p.entries, account: 'HDFC 0000', known: already, format: StatementFormat.excel);
      expect(r.map((c) => c.kind).toSet(), {MatchKind.duplicate});
    });

    test('overlapping periods: only the days not yet in are new', () {
      final p = parseStatement(fixture('hdfc_sample.csv')).entries;
      final first = classify(p.sublist(0, 4), account: 'HDFC 0000', known: const [], format: StatementFormat.pdf);
      final known = [
        for (final (i, c) in first.indexed)
          KnownTxn(
            id: i,
            date: c.entry.date,
            account: 'HDFC 0000',
            description: c.entry.description,
            debit: c.entry.debit,
            credit: c.entry.credit,
            source: sourceLabel(bank: 'HDFC', format: StatementFormat.pdf, ref: c.entry.ref),
          ),
      ];
      final second = classify(p.sublist(2), account: 'HDFC 0000', known: known, format: StatementFormat.pdf);
      expect(second.map((c) => c.kind), [
        MatchKind.duplicate,
        MatchKind.duplicate,
        MatchKind.fresh,
        MatchKind.fresh,
        MatchKind.fresh,
      ]);
    });

    test('two real same-day payments: one known, the other is still added', () {
      final r = classify(
        [entry(2, 'UPI · TEST CAFE (tea)', debit: 20), entry(2, 'UPI · TEST CAFE (tea)', debit: 20)],
        account: 'HDFC 0000',
        known: [known(1, 2, 'UPI · TEST CAFE', debit: 20)],
        format: StatementFormat.excel,
      );
      expect(r.map((c) => c.kind), [MatchKind.duplicate, MatchKind.fresh]);
    });

    test('same amount a day apart, or another name on the same day, is flagged and not ticked', () {
      final r = classify(
        [entry(3, 'UPI · TEST CAFE', debit: 99), entry(5, 'UPI · OTHER NAME', debit: 40)],
        account: 'HDFC 0000',
        known: [known(1, 2, 'UPI · TEST CAFE', debit: 99), known(2, 5, 'UPI · TEST CAFE', debit: 40)],
        format: StatementFormat.excel,
      );
      expect(r.map((c) => c.kind), [MatchKind.maybe, MatchKind.maybe]);
      expect(r.every((c) => !c.selected), isTrue);
      expect(r.first.match!.id, 1);
    });

    test('different references are different payments', () {
      final r = classify(
        [entry(2, 'UPI · TEST CAFE', debit: 20, ref: '600000000099')],
        account: 'HDFC 0000',
        known: [known(1, 2, 'UPI · TEST CAFE', debit: 20, source: 'statement (Excel) · ref 600000000004')],
        format: StatementFormat.excel,
      );
      expect(r.single.kind, MatchKind.fresh);
    });

    test('other accounts and the other direction are not matched', () {
      final r = classify(
        [entry(2, 'UPI · TEST CAFE', debit: 20)],
        account: 'HDFC 0000',
        known: [
          known(1, 2, 'UPI · TEST CAFE', debit: 20, account: 'SBI 8888'),
          known(2, 2, 'UPI · TEST CAFE', credit: 20),
        ],
        format: StatementFormat.excel,
      );
      expect(r.single.kind, MatchKind.fresh);
    });

    test('Excel wins over a PDF import of the same line', () {
      final r = classify(
        [entry(1, 'UPI · TEST CAFE (lunch)', debit: 250, ref: '600000000001')],
        account: 'HDFC 0000',
        known: [known(7, 1, 'UPI · TEST CA', debit: 250, source: 'HDFC statement (PDF) · ref 600000000001')],
        format: StatementFormat.excel,
      );
      expect(r.single.kind, MatchKind.duplicate);
      expect(r.single.replaces?.id, 7);
      final pdfAgain = classify(
        [entry(1, 'UPI · TEST CAFE (lunch)', debit: 250, ref: '600000000001')],
        account: 'HDFC 0000',
        known: [
          known(8, 1, 'UPI · TEST CAFE (lunch)', debit: 250, source: 'HDFC statement (Excel) · ref 600000000001'),
        ],
        format: StatementFormat.pdf,
      );
      expect(pdfAgain.single.replaces, isNull);
    });

    test('fixes round-trip as JSON', () {
      final f = decodeFixes(
        encodeFixes([
          const StatementFix(base: 'b', description: 'UPI · X', balanceAfter: 10, source: 'statement (Excel)'),
        ]),
      );
      expect((f.single.base, f.single.description, f.single.balanceAfter), ('b', 'UPI · X', 10.0));
      expect(decodeFixes('not json'), isEmpty);
    });
  });

  group('accounts and starter rules', () {
    test('account guess by last 4 digits, then bank', () {
      expect(guessAccount(['SBI 8888', 'HDFC 0000'], bank: 'HDFC', last4: '0000'), 'HDFC 0000');
      expect(guessAccount(['HDFC Savings', 'SBI 1'], bank: 'HDFC'), 'HDFC Savings');
      expect(guessAccount(['HDFC A', 'HDFC B'], bank: 'HDFC'), isNull);
      expect(suggestAccountName(bank: 'SBI', last4: '8888'), 'SBI 8888');
      expect(refFromSource(sourceLabel(bank: 'SBI', format: StatementFormat.pdf, ref: '600000000011')), '600000000011');
    });

    test('the shared build starts with keyword rules only', () {
      final rules = parseRules(starterRulesRows());
      expect(rules, hasLength(13));
      expect(rules.every((r) => r.type == RuleType.keyword), isTrue);
      final c = Categoriser(rules);
      expect(c.categorise(description: 'UPI · TEST CAFE (lunch)', debit: 250, credit: 0), 'Food & dining');
      expect(c.categorise(description: 'UPI · FAKE MART (groceries)', debit: 10, credit: 0), 'Groceries');
    });
  });
}
