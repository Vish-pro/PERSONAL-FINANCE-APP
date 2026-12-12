import 'package:finance_app/logic/finance.dart';
import 'package:flutter_test/flutter_test.dart';

Movement m(DateTime d, {String acct = 'A', String cat = 'Food & dining', double debit = 0, double credit = 0, double? bal}) =>
    Movement(date: d, account: acct, category: cat, debit: debit, credit: credit, balanceAfter: bal);

void main() {
  test('spending categories exclude transfers, EMIs and income', () {
    expect(isSpendingCategory('Food & dining'), isTrue);
    expect(isSpendingCategory('Something new'), isTrue);
    expect(isSpendingCategory('EMI · Sample education loan'), isFalse);
    expect(isSpendingCategory('Self transfer'), isFalse);
    expect(isSpendingCategory('Income · Salary'), isFalse);
    expect(isSpendingCategory('Credit card bill payment'), isFalse);
  });

  test('end-of-day balances use balance-after and carry forward', () {
    final eod = endOfDayBalances([
      m(DateTime(2026, 1, 1), debit: 100), // before any known balance: ignored
      m(DateTime(2026, 1, 2), debit: 50, bal: 1000),
      m(DateTime(2026, 1, 2), debit: 200), // no balance: 800
      m(DateTime(2026, 1, 4), credit: 300), // 1100
    ]);
    expect(eod['A'], {DateTime(2026, 1, 2): 800, DateTime(2026, 1, 4): 1100});
    final series = dailySeries(eod['A']!, DateTime(2026, 1, 5), 5);
    expect(series.map((p) => p.balance).toList(), [null, 800, 800, 1100, 1100]);
    expect(latestBalances(eod)['A']!.balance, 1100);
  });

  test('periods', () {
    final w = Period.of(PeriodKind.week, DateTime(2026, 12, 12)); // Saturday
    expect(w.start, DateTime(2026, 12, 7));
    expect(w.days, 7);
    expect(w.shift(1).start, DateTime(2026, 12, 14));
    final mo = Period.of(PeriodKind.month, DateTime(2026, 2, 10));
    expect(mo.days, 28);
    expect(mo.shift(-2).start, DateTime(2025, 12, 1));
  });

  test('spend by category nets refunds and skips non-spending', () {
    final p = Period.of(PeriodKind.month, DateTime(2026, 3, 1));
    final s = spendByCategory([
      m(DateTime(2026, 3, 2), debit: 500),
      m(DateTime(2026, 3, 3), credit: 100), // refund booked to the same category
      m(DateTime(2026, 3, 3), cat: 'Self transfer', debit: 9999),
      m(DateTime(2026, 4, 1), debit: 700), // outside the period
      m(DateTime(2026, 3, 9), cat: 'Shopping', credit: 50), // net negative: dropped
    ], p);
    expect(s, {'Food & dining': 400});
  });

  test('budget is prorated by days', () {
    final day = Period.of(PeriodKind.day, DateTime(2026, 4, 10));
    expect(budgetFor(3000, day), closeTo(100, 1e-9));
    final month = Period.of(PeriodKind.month, DateTime(2026, 4, 10));
    expect(budgetFor(3000, month), 3000);
    // Week across a month end mixes both months' daily rates.
    final week = Period.of(PeriodKind.week, DateTime(2026, 3, 31));
    expect(budgetFor(3100, week), closeTo(100 * 2 + 3100 / 30 * 5, 1e-9));
  });

  test('card levels warn before 30%', () {
    expect(cardLevel(2000, 10000), CardLevel.ok);
    expect(cardLevel(2600, 10000), CardLevel.near);
    expect(cardLevel(3000, 10000), CardLevel.over);
    expect(cardLevel(100, 0), CardLevel.ok);
  });

  test('next due date', () {
    expect(nextDueDate(DateTime(2026, 12, 12), 12), DateTime(2026, 12, 12));
    expect(nextDueDate(DateTime(2026, 12, 13), 12), DateTime(2027, 1, 12));
    expect(nextDueDate(DateTime(2027, 2, 1), 31), DateTime(2027, 2, 28));
  });
}
