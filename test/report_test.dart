import 'package:finance_app/logic/report.dart';
import 'package:flutter_test/flutter_test.dart';

// Made-up sample data only.
SpendItem? _row(String d, String cat, double debit, {double credit = 0, String acc = 'Bank ••1111'}) =>
    toSpendItem(
        date: DateTime.parse(d), account: acc, category: cat, description: 'Sample', debit: debit, credit: credit);

void main() {
  final items = [
    _row('2026-05-03', 'Food & dining', 400),
    _row('2026-05-20', 'Groceries', 1200),
    _row('2026-06-01', 'Food & dining', 250),
    _row('2026-06-15', 'Food & dining', 350, acc: 'Card ••2222'),
    _row('2026-06-16', 'Food & dining', 0, credit: 100), // refund
    _row('2026-06-18', 'Self transfer', 5000),
    _row('2026-06-19', 'Credit card bill payment', 9000),
    _row('2026-06-20', 'Shopping', 999),
  ].whereType<SpendItem>().toList();
  final now = DateTime(2026, 6, 25);

  test('transfers and card bill payments are not spending', () {
    expect(items.length, 6);
    expect(items.any((i) => i.category == 'Self transfer'), isFalse);
  });

  test('month spans compare with the previous month', () {
    final june = resolvePreset(RangePreset.thisMonth, now);
    expect(june, DateSpan(DateTime(2026, 6), DateTime(2026, 7)));
    expect(june.previous(), DateSpan(DateTime(2026, 5), DateTime(2026, 6)));
    expect(resolvePreset(RangePreset.last3Months, now).previous(),
        DateSpan(DateTime(2026, 1), DateTime(2026, 4)));
    final custom = DateSpan(DateTime(2026, 6, 10), DateTime(2026, 6, 20));
    expect(custom.previous(), DateSpan(DateTime(2026, 5, 31), DateTime(2026, 6, 10)));
    expect(spanLabel(june), 'Jun 2026');
    expect(spanLabel(custom), '10 Jun 2026 – 19 Jun 2026');
  });

  test('food in June compared with May', () {
    const spec = ReportSpec(categories: {'Food & dining'}, compare: CompareMode.previous);
    final r = runReport(items, spec, now);
    expect(r.main.total, 500); // 250 + 350 - 100 refund
    expect(r.other!.total, 400);
    expect(r.change, closeTo(0.25, 1e-9));
    expect(r.grouping, Grouping.day);
    expect(r.main.buckets.length, 30);
    expect(r.main.buckets[0].total, 250);
    expect(r.main.buckets[14].total, 350);
    expect(r.main.buckets[15].total, 0); // refund day never goes below zero
    expect(reportTitle(spec, now), 'Food & dining · Jun 2026 vs May 2026');
  });

  test('account filter and category totals', () {
    const spec = ReportSpec(accounts: {'Card ••2222'});
    final r = runReport(items, spec, now);
    expect(r.main.byCategory, {'Food & dining': 350});
    final all = runReport(items, const ReportSpec(preset: RangePreset.last3Months), now);
    expect(all.grouping, Grouping.week);
    expect(all.main.total, 400 + 1200 + 250 + 350 - 100 + 999);
    expect(all.categories.first, 'Groceries');
  });

  test('monthly buckets over a year', () {
    final r = runReport(items, const ReportSpec(preset: RangePreset.thisYear), now);
    expect(r.grouping, Grouping.month);
    expect(r.main.buckets.length, 12);
    expect(r.main.buckets[4].total, 1600);
    expect(r.main.buckets[4].label, 'May');
  });

  test('month groups, newest first', () {
    final g = byMonth(items);
    expect(g.map((m) => m.month), [DateTime(2026, 6), DateTime(2026, 5)]);
    expect(g.first.byCategory.keys.first, 'Shopping');
    expect(g.first.total, 250 + 350 - 100 + 999);
  });

  test('settings round trip and saved list', () {
    final spec = ReportSpec(
      categories: const {'Groceries', 'Food & dining'},
      preset: RangePreset.custom,
      customRange: DateSpan(DateTime(2026, 3, 1), DateTime(2026, 3, 15)),
      compare: CompareMode.custom,
      compareRange: DateSpan(DateTime(2025, 3, 1), DateTime(2025, 3, 15)),
      grouping: Grouping.week,
    );
    expect(ReportSpec.fromJson(spec.toJson()), spec);

    var list = <SavedReport>[];
    for (var i = 0; i < 20; i++) {
      list = recordReportUse(list, ReportSpec(grouping: Grouping.values[i % 4], accounts: {'A$i'}),
          DateTime(2026, 1, 1, 0, i));
    }
    expect(list.length, 15);
    list = setReportPinned(list, spec, true, DateTime(2026));
    list = recordReportUse(list, const ReportSpec(), DateTime(2026, 2));
    expect(list.first.spec, spec);
    expect(list[1].spec, const ReportSpec());
    expect(list.length, 16);
    final back = decodeSavedReports(encodeSavedReports(list));
    expect(back.map((r) => r.spec.key), list.map((r) => r.spec.key));
    expect(decodeSavedReports('not json'), isEmpty);
  });

  test('csv quotes text', () {
    final r = runReport(
        [_row('2026-06-02', 'Food & dining', 10.5)!], const ReportSpec(), now);
    expect(reportCsv(r).split('\n')[1], '"Jun 2026",2026-06-02,"Bank ••1111","Food & dining","Sample",10.50');
  });
}
