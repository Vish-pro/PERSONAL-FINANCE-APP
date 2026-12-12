// Pure finance calculations over plain values, independent of Flutter and
// the database, so they can be unit-tested.

/// Categories that move money around rather than spend it. Everything else,
/// including categories the nightly routine invents later, counts as spending.
bool isSpendingCategory(String category) {
  final c = category.trim().toLowerCase();
  if (c.startsWith('emi')) return false;
  if (c.startsWith('income') || c.startsWith('investments')) return false;
  const excluded = <String>{
    'credit card bill payment',
    'transfers to/from people',
    'self transfer',
    'fixed deposit',
    'refunds & reversals',
    'cashback & rewards',
  };
  return !excluded.contains(c);
}

/// Spending categories offered when adding an entry and setting budgets.
const List<String> defaultSpendCategories = <String>[
  'Food & dining',
  'Groceries',
  'Shops & merchants (UPI)',
  'Shopping',
  'Fuel & vehicle',
  'Medical & pharmacy',
  'Subscriptions',
  'Bills & utilities',
  'Entertainment',
  'Taxes',
  'Govt fees',
  'Bank charges',
  'Cash',
  'Other',
];

const List<String> defaultOtherCategories = <String>[
  'Income · Salary',
  'Income · Interest',
  'Transfers to/from people',
  'Self transfer',
  'Credit card bill payment',
  'Fixed deposit',
  'Refunds & reversals',
  'Cashback & rewards',
];

/// Minimal view of a transaction for the calculations below.
class Movement {
  const Movement({
    required this.date,
    required this.account,
    required this.category,
    required this.debit,
    required this.credit,
    this.balanceAfter,
  });

  final DateTime date;
  final String account;
  final String category;
  final double debit;
  final double credit;
  final double? balanceAfter;
}

DateTime dayOf(DateTime d) => DateTime(d.year, d.month, d.day);

bool isCardAccount(String account, {String? configured}) {
  if (configured != null && configured.isNotEmpty) return account == configured;
  return account.toLowerCase().contains('card');
}

class BalancePoint {
  const BalancePoint(this.day, this.balance);
  final DateTime day;
  final double? balance;
}

/// Running end-of-day balance per account. A row's "balance after" resets
/// the running figure; rows without one adjust it by credit minus debit.
/// [ordered] must already be sorted by date and in-day order.
Map<String, Map<DateTime, double>> endOfDayBalances(Iterable<Movement> ordered) {
  final running = <String, double>{};
  final out = <String, Map<DateTime, double>>{};
  for (final m in ordered) {
    final current = running[m.account];
    double? next;
    if (m.balanceAfter != null) {
      next = m.balanceAfter;
    } else if (current != null) {
      next = current + m.credit - m.debit;
    }
    if (next == null) continue;
    running[m.account] = next;
    (out[m.account] ??= <DateTime, double>{})[dayOf(m.date)] = next;
  }
  return out;
}

/// Day-by-day series ending at [end], carrying the last known balance forward.
List<BalancePoint> dailySeries(Map<DateTime, double> eod, DateTime end, int days) {
  final sortedDays = eod.keys.toList()..sort();
  final points = <BalancePoint>[];
  final start = dayOf(end).subtract(Duration(days: days - 1));
  double? last;
  var i = 0;
  while (i < sortedDays.length && sortedDays[i].isBefore(start)) {
    last = eod[sortedDays[i]];
    i++;
  }
  for (var d = 0; d < days; d++) {
    final day = DateTime(start.year, start.month, start.day + d);
    while (i < sortedDays.length && !sortedDays[i].isAfter(day)) {
      last = eod[sortedDays[i]];
      i++;
    }
    points.add(BalancePoint(day, last));
  }
  return points;
}

class LatestBalance {
  const LatestBalance(this.balance, this.asOf);
  final double balance;
  final DateTime asOf;
}

Map<String, LatestBalance> latestBalances(Map<String, Map<DateTime, double>> eod) => {
      for (final e in eod.entries)
        if (e.value.isNotEmpty)
          e.key: () {
            final last = e.value.keys.reduce((a, b) => a.isAfter(b) ? a : b);
            return LatestBalance(e.value[last]!, last);
          }(),
    };

enum PeriodKind { day, week, month }

class Period {
  const Period(this.kind, this.start, this.end);

  /// Inclusive start, exclusive end, both at midnight.
  final PeriodKind kind;
  final DateTime start;
  final DateTime end;

  int get days => end.difference(start).inDays;

  factory Period.of(PeriodKind kind, DateTime anchor) {
    final d = dayOf(anchor);
    switch (kind) {
      case PeriodKind.day:
        return Period(kind, d, DateTime(d.year, d.month, d.day + 1));
      case PeriodKind.week:
        final monday = DateTime(d.year, d.month, d.day - (d.weekday - 1));
        return Period(kind, monday, DateTime(monday.year, monday.month, monday.day + 7));
      case PeriodKind.month:
        return Period(kind, DateTime(d.year, d.month), DateTime(d.year, d.month + 1));
    }
  }

  Period shift(int by) {
    switch (kind) {
      case PeriodKind.day:
        return Period.of(kind, DateTime(start.year, start.month, start.day + by));
      case PeriodKind.week:
        return Period.of(kind, DateTime(start.year, start.month, start.day + 7 * by));
      case PeriodKind.month:
        return Period.of(kind, DateTime(start.year, start.month + by));
    }
  }

  bool contains(DateTime t) => !t.isBefore(start) && t.isBefore(end);
}

int daysInMonth(int year, int month) => DateTime(year, month + 1, 0).day;

/// Net spend per spending category in [p]: debits minus credits (refunds
/// booked under the same category reduce it), never below zero.
Map<String, double> spendByCategory(Iterable<Movement> all, Period p) {
  final out = <String, double>{};
  for (final m in all) {
    if (!p.contains(m.date) || !isSpendingCategory(m.category)) continue;
    out.update(m.category, (v) => v + m.debit - m.credit,
        ifAbsent: () => m.debit - m.credit);
  }
  out.removeWhere((_, v) => v <= 0);
  return out;
}

/// The share of a monthly budget that belongs to [p], prorated by day.
double budgetFor(double monthly, Period p) {
  if (p.kind == PeriodKind.month) return monthly;
  var total = 0.0;
  for (var d = 0; d < p.days; d++) {
    final day = DateTime(p.start.year, p.start.month, p.start.day + d);
    total += monthly / daysInMonth(day.year, day.month);
  }
  return total;
}

enum CardLevel { ok, near, over }

/// [warnPct] is the line to stay under (30 by default); "near" starts five
/// points before it so the warning arrives before you cross.
CardLevel cardLevel(double used, double limit, {double warnPct = 30}) {
  if (limit <= 0) return CardLevel.ok;
  final pct = used / limit * 100;
  if (pct >= warnPct) return CardLevel.over;
  if (pct >= warnPct - 5) return CardLevel.near;
  return CardLevel.ok;
}

/// Next date on which day-of-month [dueDay] falls, today included.
DateTime nextDueDate(DateTime today, int dueDay) {
  final t = dayOf(today);
  DateTime clampDay(int y, int m) => DateTime(y, m, dueDay.clamp(1, daysInMonth(y, m)));
  final thisMonth = clampDay(t.year, t.month);
  return thisMonth.isBefore(t) ? clampDay(t.year, t.month + 1) : thisMonth;
}
