import 'package:finance_app/logic/report.dart';
import 'package:finance_app/ui/report_export.dart';
import 'package:finance_app/ui/report_tables.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:intl/date_symbol_data_local.dart';

// Made-up sample data only.
void main() {
  setUpAll(() => initializeDateFormatting('en_IN'));
  final items = [
    for (var d = 1; d <= 60; d++)
      toSpendItem(
        date: DateTime(2026, 5, d),
        account: d.isEven ? 'Demo Card ••3333' : 'Demo Bank ••1111',
        category: ['Food & dining', 'Groceries', 'Shopping', 'Fuel', 'Medical', 'Bills', 'Entertainment', 'Travel', 'Gifts'][d % 9],
        description: 'Sample “shop” – ₹ ${d * 10}',
        debit: d * 37.5,
        credit: 0,
      )!,
  ];
  final now = DateTime(2026, 6, 20);

  test('pdf builds with and without a comparison', () async {
    for (final spec in [
      const ReportSpec(compare: CompareMode.previous),
      const ReportSpec(preset: RangePreset.last3Months, grouping: Grouping.month),
      ReportSpec(preset: RangePreset.custom, customRange: DateSpan(DateTime(2026, 6, 5), DateTime(2026, 6, 6))),
    ]) {
      final r = runReport(items, spec, now);
      for (final line in [false, true]) {
        final bytes = await buildReportPdf(r, reportTitle(spec, now), line: line, pivot: runPivot(r.main.items, spec));
        expect(String.fromCharCodes(bytes.take(4)), '%PDF');
      }
    }
  });

  test('pdf with wide pivots', () async {
    for (final spec in const [
      ReportSpec(preset: RangePreset.last3Months, pivotRows: PivotField.merchant, pivotCols: PivotField.day),
      ReportSpec(preset: RangePreset.last3Months, pivotRows: PivotField.week, pivotCols: PivotField.category, pivotValue: PivotValue.average),
      ReportSpec(preset: RangePreset.last3Months, pivotRows: PivotField.account, pivotValue: PivotValue.count),
    ]) {
      final r = runReport(items, spec, now);
      final bytes = await buildReportPdf(r, reportTitle(spec, now), pivot: runPivot(r.main.items, spec));
      expect(String.fromCharCodes(bytes.take(4)), '%PDF');
    }
  });

  test('tables and text helpers', () {
    final r = runReport(items, const ReportSpec(compare: CompareMode.previous), now);
    final t = categoryTable(r);
    expect(t.headers, ['Category', 'Jun 2026', 'Share', 'May 2026', 'Change']);
    expect(t.rows.last.first, 'Total');
    expect(trendTable(r).rows.length, 31); // June has 30 days, May 31
    expect(changeText(150, 100), '+50%');
    expect(changeText(50, 100), '−50%');
    expect(changeText(10, 0), 'new');
    expect(pdfText('₹10 – “ok” ••12'), 'Rs 10 - "ok" **12');
    expect(reportFileName('Food & dining · Jun 2026 vs May 2026', 'pdf'), 'Money - Food & dining Jun 2026 vs May 2026.pdf');
    expect(csvBytes('a').take(3), [0xEF, 0xBB, 0xBF]);
  });
}
