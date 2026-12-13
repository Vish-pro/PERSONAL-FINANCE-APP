import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:path_provider/path_provider.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:share_plus/share_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../logic/report.dart';
import 'format.dart';
import 'report_tables.dart';

/// The PDF's built-in font covers Latin-1 only, so swap what it can't draw.
String pdfText(String s) {
  final out = StringBuffer();
  for (final r in s.replaceAll('₹', 'Rs ').runes) {
    out.write(switch (r) {
      0x2013 || 0x2014 || 0x2212 => '-',
      0x2018 || 0x2019 => "'",
      0x201C || 0x201D => '"',
      0x2022 => '*',
      0x2026 => '...',
      _ when r < 256 => String.fromCharCode(r),
      _ => '?',
    });
  }
  return out.toString();
}

PdfColor _pdf(int argb) => PdfColor.fromInt(argb);

const _mainColor = 0xFF3F6FD8;
const _otherColor = 0xFFB4C3E8;

/// A PDF with the report's charts and tables.
Future<Uint8List> buildReportPdf(ReportResult r, String title, {bool line = false, PivotResult? pivot}) async {
  final doc = pw.Document(title: pdfText(title), creator: 'Money');
  final small = pw.TextStyle(fontSize: 8, color: PdfColors.grey700);
  final now = DateTime.now();

  pw.Widget heading(String s) => pw.Padding(
        padding: const pw.EdgeInsets.only(top: 18, bottom: 8),
        child: pw.Text(pdfText(s), style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
      );

  pw.Widget table(({List<String> headers, List<List<String>> rows}) t, {bool boldLast = false, int textCols = 1}) =>
      pw.TableHelper.fromTextArray(
        headers: t.headers.map(pdfText).toList(),
        data: [for (final row in t.rows) row.map(pdfText).toList()],
        headerStyle: pw.TextStyle(fontSize: 9, fontWeight: pw.FontWeight.bold),
        cellStyle: const pw.TextStyle(fontSize: 9),
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
        cellAlignment: pw.Alignment.centerRight,
        cellAlignments: {for (var i = 0; i < textCols; i++) i: pw.Alignment.centerLeft},
        headerAlignments: {for (var i = 0; i < textCols; i++) i: pw.Alignment.centerLeft},
        border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: PdfColors.grey300, width: .5)),
        cellPadding: const pw.EdgeInsets.symmetric(horizontal: 4, vertical: 3),
        cellDecoration: boldLast
            ? (i, d, row) => row == t.rows.length ? const pw.BoxDecoration(color: PdfColors.grey100) : const pw.BoxDecoration()
            : null,
      );

  pw.Widget legend(List<(String, int)> items) => pw.Wrap(spacing: 14, runSpacing: 4, children: [
        for (final (label, color) in items)
          pw.Row(mainAxisSize: pw.MainAxisSize.min, children: [
            pw.Container(width: 8, height: 8, color: _pdf(color)),
            pw.SizedBox(width: 4),
            pw.Text(pdfText(label), style: small),
          ]),
      ]);

  pw.Widget? trendChart() {
    final a = r.main.buckets;
    final b = r.other?.buckets;
    final n = math.max(a.length, b?.length ?? 0);
    if (n < 2) return null;
    var maxV = 0.0;
    for (final x in [...a, ...?b]) {
      maxV = math.max(maxV, x.total);
    }
    final step = _niceStep(maxV <= 0 ? 1 : maxV);
    final top = step * math.max(1, (maxV / step).ceil());
    final ticks = [for (var v = 0.0; v <= top + 1e-6; v += step) v];
    final every = math.max(1, (n / 12).ceil());
    final labels = [for (var i = 0; i < n; i++) i < a.length ? a[i].label : b![i].label];
    const plotW = 470.0;
    final barW = math.max(1.5, plotW / n * (b == null ? .55 : .35));
    List<pw.PointChartValue> pts(List<Bucket> s) =>
        [for (var i = 0; i < s.length; i++) pw.PointChartValue(i.toDouble(), s[i].total)];
    return pw.SizedBox(
      height: 190,
      child: pw.Chart(
        grid: pw.CartesianGrid(
          xAxis: pw.FixedAxis(
            [for (var i = 0; i < n; i++) i],
            format: (v) => v.toInt() % every == 0 ? pdfText(labels[v.toInt()]) : '',
            textStyle: small,
            marginStart: 12,
            marginEnd: 12,
            ticks: true,
          ),
          yAxis: pw.FixedAxis(
            ticks,
            format: (v) => pdfText(_compact(v.toDouble())),
            textStyle: small,
            divisions: true,
            divisionsColor: PdfColors.grey300,
          ),
        ),
        datasets: line
            ? [
                pw.LineDataSet(data: pts(a), color: _pdf(_mainColor), pointSize: n > 40 ? 0.01 : 2),
                if (b != null) pw.LineDataSet(data: pts(b), color: _pdf(_otherColor), pointSize: n > 40 ? 0.01 : 2),
              ]
            : [
                pw.BarDataSet(data: pts(a), color: _pdf(_mainColor), width: barW, offset: b == null ? 0 : -barW / 2),
                if (b != null) pw.BarDataSet(data: pts(b), color: _pdf(_otherColor), width: barW, offset: barW / 2),
              ],
      ),
    );
  }

  pw.Widget? donut() {
    final entries = r.main.byCategory.entries.toList()..sort((x, y) => y.value.compareTo(x.value));
    if (entries.isEmpty) return null;
    final shown = entries.take(7).toList();
    final rest = entries.skip(7).fold(0.0, (s, e) => s + e.value);
    final slices = [
      for (final e in shown) (e.key, e.value, categoryStyle(e.key).color.toARGB32()),
      if (rest > 0) ('Other', rest, 0xFF9AA3AF),
    ];
    final total = r.main.total;
    return pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.center, children: [
      pw.SizedBox(
        width: 150,
        height: 150,
        child: pw.Chart(
          grid: pw.PieGrid(),
          datasets: [
            for (final s in slices)
              pw.PieDataSet(
                value: s.$2,
                color: _pdf(s.$3),
                innerRadius: 38,
                legendPosition: pw.PieLegendPosition.none,
              ),
          ],
        ),
      ),
      pw.SizedBox(width: 24),
      pw.Expanded(
        child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
          for (final s in slices)
            pw.Padding(
              padding: const pw.EdgeInsets.symmetric(vertical: 2),
              child: pw.Row(children: [
                pw.Container(width: 8, height: 8, color: _pdf(s.$3)),
                pw.SizedBox(width: 6),
                pw.Expanded(child: pw.Text(pdfText(s.$1), style: const pw.TextStyle(fontSize: 9))),
                pw.Text(pdfText(pct(s.$2 / total * 100)), style: const pw.TextStyle(fontSize: 9)),
              ]),
            ),
        ]),
      ),
    ]);
  }

  pw.Widget compareBars() {
    final o = r.other!;
    final cats = r.categories.take(12).toList();
    var maxV = 0.0;
    for (final c in cats) {
      maxV = math.max(maxV, math.max(r.main.byCategory[c] ?? 0, o.byCategory[c] ?? 0));
    }
    pw.Widget bar(double v, int color) => pw.Row(children: [
          pw.Container(width: maxV == 0 ? 0 : math.max(1, 300 * v / maxV), height: 7, color: _pdf(color)),
          pw.SizedBox(width: 4),
          pw.Text(pdfText(_compact(v)), style: small),
        ]);
    return pw.Column(children: [
      for (final c in cats)
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 3),
          child: pw.Row(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
            pw.SizedBox(width: 120, child: pw.Text(pdfText(c), style: const pw.TextStyle(fontSize: 9))),
            pw.Expanded(
              child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
                bar(r.main.byCategory[c] ?? 0, _mainColor),
                pw.SizedBox(height: 2),
                bar(o.byCategory[c] ?? 0, _otherColor),
              ]),
            ),
          ]),
        ),
    ]);
  }

  List<pw.Widget> pivotSection(PivotResult p) {
    if (p.rows.isEmpty) return [];
    String val(PivotCell? c) => c == null || c.count == 0
        ? '-'
        : p.value == PivotValue.count
            ? c.count.toString()
            : inr(c.value(p.value));
    final shown = p.rows.take(15).toList();
    final maxV = shown.map((x) => p.rowValue(x.key)).fold(0.0, math.max);
    final many = p.cols.length > 5;
    final cellStyle = pw.TextStyle(fontSize: many ? 6.5 : 9);
    const maxPivotRows = 300;
    return [
      heading('Pivot: ${pivotFieldLabels[p.rowsField]}'
          '${p.cols.isEmpty ? '' : ' by ${pivotFieldLabels[p.colsField]!.toLowerCase()}'}'
          ' (${pivotValueLabels[p.value]!.toLowerCase()})'),
      for (final x in shown)
        pw.Padding(
          padding: const pw.EdgeInsets.symmetric(vertical: 2),
          child: pw.Row(children: [
            pw.SizedBox(width: 120, child: pw.Text(pdfText(x.label), style: const pw.TextStyle(fontSize: 9), maxLines: 1)),
            pw.Container(
                width: maxV == 0 ? 0 : math.max(1, 300 * p.rowValue(x.key) / maxV), height: 7, color: _pdf(_mainColor)),
            pw.SizedBox(width: 4),
            pw.Text(pdfText(val(p.rowTotals[x.key])), style: small),
          ]),
        ),
      pw.SizedBox(height: 10),
      pw.TableHelper.fromTextArray(
        headers: [
          pdfText(pivotFieldLabels[p.rowsField]!),
          for (final c in p.cols) pdfText(c.label),
          p.cols.isEmpty ? pdfText(pivotValueLabels[p.value]!) : 'Total',
        ],
        data: [
          for (final x in p.rows.take(maxPivotRows))
            [pdfText(x.label), for (final c in p.cols) pdfText(val(p.cell(x.key, c.key))), pdfText(val(p.rowTotals[x.key]))],
          ['Total', for (final c in p.cols) pdfText(val(p.colTotals[c.key])), pdfText(val(p.total))],
        ],
        headerStyle: cellStyle.copyWith(fontWeight: pw.FontWeight.bold),
        cellStyle: cellStyle,
        headerDecoration: const pw.BoxDecoration(color: PdfColors.grey200),
        cellAlignment: pw.Alignment.centerRight,
        cellAlignments: {0: pw.Alignment.centerLeft},
        headerAlignments: {0: pw.Alignment.centerLeft},
        border: const pw.TableBorder(horizontalInside: pw.BorderSide(color: PdfColors.grey300, width: .5)),
        cellPadding: pw.EdgeInsets.symmetric(horizontal: many ? 2 : 4, vertical: 3),
        columnWidths: {0: const pw.FlexColumnWidth(2.2)},
        defaultColumnWidth: const pw.FlexColumnWidth(),
      ),
      if (p.rows.length > maxPivotRows)
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 6),
          child: pw.Text('Showing $maxPivotRows of ${p.rows.length} rows. The pivot CSV has them all.', style: small),
        ),
    ];
  }

  final mainLabel = spanLabel(r.main.span);
  final otherLabel = r.other == null ? null : spanLabel(r.other!.span);
  final seriesLegend = [(mainLabel, _mainColor), if (otherLabel != null) (otherLabel, _otherColor)];
  final trend = trendChart();
  final share = donut();
  const maxRows = 500;
  final items = r.main.items;

  doc.addPage(pw.MultiPage(
    pageFormat: PdfPageFormat.a4,
    margin: const pw.EdgeInsets.all(36),
    footer: (ctx) => pw.Row(mainAxisAlignment: pw.MainAxisAlignment.spaceBetween, children: [
      pw.Text(pdfText('Made with Money on ${dayFmt.format(now)}'), style: small),
      pw.Text('${ctx.pageNumber} / ${ctx.pagesCount}', style: small),
    ]),
    build: (ctx) => [
      pw.Text(pdfText(title), style: pw.TextStyle(fontSize: 17, fontWeight: pw.FontWeight.bold)),
      pw.SizedBox(height: 10),
      pw.Row(children: [
        _stat('Spent in $mainLabel', inr(r.main.total)),
        if (r.other != null) ...[
          _stat('Spent in $otherLabel', inr(r.other!.total)),
          _stat('Change', changeText(r.main.total, r.other!.total)),
        ],
        _stat('Entries', '${items.length}'),
      ]),
      if (pivot != null) ...pivotSection(pivot),
      heading('Spending over time'),
      if (trend != null) ...[trend, pw.SizedBox(height: 6), legend(seriesLegend), pw.SizedBox(height: 10)],
      table(trendTable(r)),
      heading('By category'),
      ?share,
      if (share != null) pw.SizedBox(height: 10),
      if (r.other != null) ...[compareBars(), pw.SizedBox(height: 6), legend(seriesLegend), pw.SizedBox(height: 10)],
      table(categoryTable(r), boldLast: true),
      heading('Entries in $mainLabel'),
      if (items.isEmpty)
        pw.Text('No spending matches these filters.', style: small)
      else
        table((
          headers: ['Date', 'Description', 'Category', 'Account', 'Amount'],
          rows: [
            for (final i in items.take(maxRows))
              [shortDayFmt.format(i.date), i.description.isEmpty ? i.category : i.description, i.category, i.account, inr(i.amount, paise: true)],
          ],
        ), textCols: 4),
      if (items.length > maxRows)
        pw.Padding(
          padding: const pw.EdgeInsets.only(top: 6),
          child: pw.Text('Showing the latest $maxRows of ${items.length} entries. The CSV has them all.', style: small),
        ),
    ],
  ));
  return doc.save();
}

pw.Widget _stat(String label, String value) => pw.Expanded(
      child: pw.Column(crossAxisAlignment: pw.CrossAxisAlignment.start, children: [
        pw.Text(pdfText(label), style: const pw.TextStyle(fontSize: 8, color: PdfColors.grey700)),
        pw.Text(pdfText(value), style: pw.TextStyle(fontSize: 13, fontWeight: pw.FontWeight.bold)),
      ]),
    );

double _niceStep(double max) {
  final raw = max / 4;
  final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
  final f = raw / mag;
  final nice = f <= 1 ? 1 : f <= 2 ? 2 : f <= 2.5 ? 2.5 : f <= 5 ? 5 : 10;
  return nice * mag;
}

String _compact(double v) {
  final a = v.abs();
  String n(double x) => x >= 10 ? x.toStringAsFixed(0) : x.toStringAsFixed(1).replaceAll('.0', '');
  if (a >= 1e7) return 'Rs ${n(v / 1e7)}Cr';
  if (a >= 1e5) return 'Rs ${n(v / 1e5)}L';
  if (a >= 1e3) return 'Rs ${n(v / 1e3)}k';
  return 'Rs ${v.toStringAsFixed(0)}';
}

String reportFileName(String title, String ext) {
  final base = title
      .replaceAll(RegExp(r'[^A-Za-z0-9 &+\-]'), ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final short = base.length > 70 ? base.substring(0, 70).trim() : base;
  return 'Money - $short.$ext';
}

/// Hands the file to the user: the share sheet on phones (save to Files,
/// Drive, WhatsApp…), the Downloads folder on Windows, opened right away.
/// Returns where it was saved on desktop, or null when it was shared.
Future<String?> deliverFile(String name, List<int> bytes, String mimeType) async {
  if (Platform.isAndroid || Platform.isIOS) {
    final dir = await getTemporaryDirectory();
    final f = File('${dir.path}${Platform.pathSeparator}$name');
    await f.writeAsBytes(bytes, flush: true);
    await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: mimeType)], subject: name));
    return null;
  }
  final dir = await getDownloadsDirectory() ?? await getApplicationDocumentsDirectory();
  var f = File('${dir.path}${Platform.pathSeparator}$name');
  final dot = name.lastIndexOf('.');
  for (var i = 2; await f.exists(); i++) {
    f = File('${dir.path}${Platform.pathSeparator}${name.substring(0, dot)} ($i)${name.substring(dot)}');
  }
  await f.writeAsBytes(bytes, flush: true);
  await launchUrl(Uri.file(f.path));
  return f.path;
}

/// UTF-8 with a byte-order mark so Excel shows ₹ and names correctly.
List<int> csvBytes(String csv) => [0xEF, 0xBB, 0xBF, ...utf8.encode(csv)];
