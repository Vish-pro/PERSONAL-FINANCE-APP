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
    expect(reportCsv(r).split('\n')[1], '"Jun 2026",2026-06-02,"Bank ••1111","Food & dining","Sample","Sample",10.50');
  });

  group('merchants', () {
    test('clean names from descriptions', () {
      expect(merchantOf('UPI · DEMO FOODS PRIVATE LIMIT'), 'Demo Foods');
      expect(merchantOf('UPI · SAMPLE SUPERMARTS LT'), 'Sample Supermarts');
      expect(merchantOf('UPI · MR DEMO SHOPKEEPER'), 'Demo Shopkeeper');
      expect(merchantOf('ACH auto-debit · Razorpay (Demo EMI)'), 'Razorpay');
      expect(merchantOf("Big Daddy's"), "Big Daddy's");
      expect(merchantOf('Cafe Sample', 'Food & dining'), 'Cafe Sample');
      expect(merchantOf('', 'Groceries'), 'Groceries');
      expect(merchantKeyOf("Big Daddy's"), merchantKeyOf('BIG DADDYS'));
      expect(merchantKeyOf('Sri Demo'), merchantKeyOf('SRIDEMO'));
    });

    test('variants and cut-off names group together', () {
      final items = groupMerchants([
        for (final d in ["UPI · BIG DADDYS", "Big Daddy's", 'Big Daddys', 'UPI · DEMOSUPERMARKET', 'UPI · DEMOSUPERMAR', 'UPI · CAFE'])
          _row('2026-06-02', 'Food & dining', 100)!.withMerchant(merchantOf(d), merchantKeyOf(merchantOf(d))),
      ]);
      final t = merchantTotals(items);
      expect(t.length, 3);
      expect(t.first.count, 3);
      expect(t[1].count, 2);
      expect(t[1].name, 'Demosupermarket');
    });

    test('filter by merchant and search', () {
      final items = groupMerchants([
        toSpendItem(date: DateTime(2026, 6, 2), account: 'A', category: 'Food & dining', description: 'UPI · DEMO CAFE', debit: 120, credit: 0)!,
        toSpendItem(date: DateTime(2026, 6, 3), account: 'A', category: 'Food & dining', description: 'UPI · OTHER PLACE', debit: 80, credit: 0)!,
        toSpendItem(date: DateTime(2026, 5, 3), account: 'A', category: 'Food & dining', description: 'Demo Cafe', debit: 60, credit: 0)!,
      ]);
      final key = merchantKeyOf('Demo Cafe');
      final spec = ReportSpec(merchants: {key}, compare: CompareMode.previous);
      final r = runReport(items, spec, DateTime(2026, 6, 20));
      expect(r.main.total, 120);
      expect(r.other!.total, 60);
      expect(reportTitle(spec, DateTime(2026, 6, 20), merchantNames: {key: 'Demo Cafe'}), 'Demo Cafe · Jun 2026 vs May 2026');
      expect(runReport(items, const ReportSpec(search: 'other'), DateTime(2026, 6, 20)).main.total, 80);
      expect(runReport(items, const ReportSpec(search: 'democafe'), DateTime(2026, 6, 20)).main.total, 120);
      expect(ReportSpec.fromJson(spec.toJson()), spec);
    });
  });

  group('pivot', () {
    final items = groupMerchants([
      for (var m = 1; m <= 4; m++)
        for (final (cat, shop, amt) in [('Food & dining', 'UPI · DEMO CAFE', 100.0), ('Groceries', 'UPI · DEMO MART', 300.0), ('Food & dining', 'UPI · DEMO DINER', 50.0)])
          toSpendItem(date: DateTime(2026, m, 10), account: m.isEven ? 'Card' : 'Bank', category: cat, description: shop, debit: amt * m, credit: 0)!,
    ]);

    test('rows only', () {
      final p = runPivot(items, const ReportSpec());
      expect(p.rows.map((r) => r.label), ['Groceries', 'Food & dining']);
      expect(p.rowValue('Groceries'), 300.0 * 10);
      expect(p.cols, isEmpty);
      expect(p.total.count, 12);
    });

    test('merchant by month, average and count', () {
      var p = runPivot(items, const ReportSpec(pivotRows: PivotField.merchant, pivotCols: PivotField.month));
      expect(p.rows.first.label, 'Demo Mart');
      expect(p.cols.map((c) => c.label), ['Jan 2026', 'Feb 2026', 'Mar 2026', 'Apr 2026']);
      expect(p.cell(p.rows.first.key, '2026-03')!.sum, 900);
      p = runPivot(items, const ReportSpec(pivotRows: PivotField.account, pivotCols: PivotField.category, pivotValue: PivotValue.average));
      expect(p.rowValue('Card'), (150 * 2 + 300 * 2 + 150 * 4 + 300 * 4) / 6);
      expect(p.cell('Bank', 'Groceries')!.value(PivotValue.count), 2);
      final csv = pivotCsv(p).trim().split('\n');
      expect(csv.first, '"Account (Average per entry)","Groceries","Food & dining","Total"');
      expect(csv.last.startsWith('"Total"'), isTrue);
    });

    test('many columns fold into Other / Earlier', () {
      var p = runPivot(items, const ReportSpec(pivotCols: PivotField.merchant), maxCols: 2);
      expect(p.cols.map((c) => c.label), ['Demo Mart', 'Other']);
      expect(p.colTotals[pivotOtherKey]!.count, 8);
      p = runPivot(items, const ReportSpec(pivotCols: PivotField.month), maxCols: 3);
      expect(p.cols.map((c) => c.label), ['Earlier', 'Mar 2026', 'Apr 2026']);
      expect(p.cell('Groceries', pivotOtherKey)!.sum, 900);
    });

    test('same field for rows and columns means no columns', () {
      final p = runPivot(items, const ReportSpec(pivotRows: PivotField.month, pivotCols: PivotField.month));
      expect(p.cols, isEmpty);
      expect(p.rows.map((r) => r.key), ['2026-01', '2026-02', '2026-03', '2026-04']);
    });
  });
}
