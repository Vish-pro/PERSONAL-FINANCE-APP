import 'dart:math' as math;

import '../logic/report.dart';
import 'format.dart';

/// Change from [before] to [now] as text: "+25%", "−10%", "new" or "–".
String changeText(double now, double before) {
  if (before == 0) return now > 0 ? 'new' : '–';
  final c = (now - before) / before * 100;
  if (c.abs() < 0.05) return '0%';
  return '${c > 0 ? '+' : '−'}${pct(c.abs())}';
}

String groupingHeader(Grouping g) => switch (g) {
      Grouping.day || Grouping.auto => 'Day',
      Grouping.week => 'Week of',
      Grouping.month => 'Month',
    };

/// Rows under the trend chart: one per bar.
({List<String> headers, List<List<String>> rows}) trendTable(ReportResult r) {
  final a = r.main.buckets;
  final b = r.other?.buckets;
  final n = math.max(a.length, b?.length ?? 0);
  return (
    headers: [
      groupingHeader(r.grouping),
      spanLabel(r.main.span),
      if (b != null) ...[spanLabel(r.other!.span), 'Change'],
    ],
    rows: [
      for (var i = 0; i < n; i++)
        [
          i < a.length ? a[i].label : '${b![i].label} (${spanLabel(r.other!.span)})',
          i < a.length ? inr(a[i].total) : '–',
          if (b != null) ...[
            i < b.length ? inr(b[i].total) : '–',
            changeText(i < a.length ? a[i].total : 0, i < b.length ? b[i].total : 0),
          ],
        ],
    ],
  );
}

/// Rows under the category charts, with a total row last.
({List<String> headers, List<List<String>> rows}) categoryTable(ReportResult r) {
  final o = r.other;
  final total = r.main.total;
  return (
    headers: [
      'Category',
      spanLabel(r.main.span),
      'Share',
      if (o != null) ...[spanLabel(o.span), 'Change'],
    ],
    rows: [
      for (final c in r.categories)
        [
          c,
          inr(r.main.byCategory[c] ?? 0),
          total == 0 ? '–' : pct((r.main.byCategory[c] ?? 0) / total * 100),
          if (o != null) ...[
            inr(o.byCategory[c] ?? 0),
            changeText(r.main.byCategory[c] ?? 0, o.byCategory[c] ?? 0),
          ],
        ],
      [
        'Total',
        inr(total),
        total == 0 ? '–' : '100%',
        if (o != null) ...[inr(o.total), changeText(total, o.total)],
      ],
    ],
  );
}
