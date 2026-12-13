import 'package:finance_app/data/sheet_parse.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('parseSheetDate', () {
    test('serial numbers', () {
      expect(parseSheetDate(45658), DateTime(2025, 1, 1));
      expect(parseSheetDate('45658'), DateTime(2025, 1, 1));
    });
    test('text formats', () {
      expect(parseSheetDate('2026-03-05'), DateTime(2026, 3, 5));
      expect(parseSheetDate('05-Mar-2026'), DateTime(2026, 3, 5));
      expect(parseSheetDate('5/3/2026'), DateTime(2026, 3, 5));
    });
    test('blank and junk', () {
      expect(parseSheetDate(''), isNull);
      expect(parseSheetDate(null), isNull);
      expect(parseSheetDate('soon'), isNull);
    });
  });

  group('parseAmount', () {
    test('rupee strings', () {
      expect(parseAmount('₹1,23,456.50'), 123456.5);
      expect(parseAmount('Rs. 99'), 99);
      expect(parseAmount('(200)'), -200);
      expect(parseAmount(12), 12.0);
    });
    test('blanks', () {
      expect(parseAmount('-'), isNull);
      expect(parseAmount(''), isNull);
      expect(parseAmount('n/a'), isNull);
    });
  });

  test('parseTransactions skips incomplete rows and defaults category', () {
    final rows = parseTransactions([
      [45658, 'Test Bank ••0001', 'Coffee', 'Food & dining', 120, '', 880, 'Alert email', ''],
      ['', 'Test Bank ••0001', 'No date'],
      [45659, 'Test Bank ••0001', 'Salary', '', '', '₹5,000', '', 'Statement', 'Yes'],
    ]);
    expect(rows, hasLength(2));
    expect(rows[0].debit, 120);
    expect(rows[0].balanceAfter, 880);
    expect(rows[1].category, 'Uncategorized');
    expect(rows[1].credit, 5000);
    expect(rows[1].inferred, isTrue);
    expect(rows[1].row, 2);
  });

  test('base key ignores case and punctuation in description', () {
    String k(String d) => baseKey(
        date: DateTime(2026, 1, 2), account: 'A', debit: 10, credit: 0, description: d);
    expect(k('UPI-Coffee Shop'), k('upi coffee  shop'));
    expect(k('Coffee'), isNot(k('Tea')));
  });

  test('uniqueKeys numbers duplicates so identical rows both survive', () {
    expect(uniqueKeys(['a', 'b', 'a', 'a']), ['a#0', 'b#0', 'a#1', 'a#2']);
  });

  test('parseLoans reads the EMI tab layout', () {
    final loans = parseLoans([
      ['Sample loan', 'Lender X', '₹12,000', '₹2,000', '6', '', '', '2', '1', '3', '₹6,000', 'Active', '3', '₹6,000', 46000, ''],
      ['', '', '', ''],
    ]);
    expect(loans, hasLength(1));
    expect(loans.single.emi, 2000);
    expect(loans.single.paid, 3);
    expect(loans.single.amountLeft, 6000);
    expect(loans.single.nextDue, isNotNull);
  });

  test('toSheetRow writes ISO dates and leaves zero amounts blank', () {
    final row = SheetTxn(
      date: DateTime(2026, 12, 1),
      account: 'A',
      description: 'd',
      category: 'c',
      debit: 50,
      credit: 0,
      balanceAfter: null,
      source: 'App entry',
      inferred: false,
      row: 0,
    ).toSheetRow();
    expect(row, ['2026-12-01', 'A', 'd', 'c', 50.0, '', '', 'App entry', '']);
  });
}
