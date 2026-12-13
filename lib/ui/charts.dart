import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'format.dart';

/// "₹1.2L", "₹12k" for axis labels.
String compactInr(double v) {
  final a = v.abs();
  String n(double x) => x >= 10 ? x.toStringAsFixed(0) : x.toStringAsFixed(1).replaceAll('.0', '');
  if (a >= 1e7) return '₹${n(v / 1e7)}Cr';
  if (a >= 1e5) return '₹${n(v / 1e5)}L';
  if (a >= 1e3) return '₹${n(v / 1e3)}k';
  return inr(v);
}

/// One or two series over the same x labels, as bars (grouped when two) or
/// as lines.
class TrendChart extends StatelessWidget {
  const TrendChart({
    super.key,
    required this.labels,
    required this.series,
    required this.colors,
    this.line = false,
    this.height = 220,
  });

  final List<String> labels;
  final List<List<double>> series;
  final List<Color> colors;
  final bool line;
  final double height;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SizedBox(
      height: height,
      width: double.infinity,
      child: CustomPaint(
        painter: _TrendPainter(
          labels: labels,
          series: series,
          colors: colors,
          line: line,
          text: theme.textTheme.labelSmall!.copyWith(color: theme.colorScheme.onSurfaceVariant),
          grid: theme.colorScheme.outlineVariant,
        ),
      ),
    );
  }
}

class _TrendPainter extends CustomPainter {
  _TrendPainter({
    required this.labels,
    required this.series,
    required this.colors,
    required this.line,
    required this.text,
    required this.grid,
  });

  final List<String> labels;
  final List<List<double>> series;
  final List<Color> colors;
  final bool line;
  final TextStyle text;
  final Color grid;

  TextPainter _tp(String s) =>
      TextPainter(text: TextSpan(text: s, style: text), textDirection: TextDirection.ltr)..layout();

  static double _niceStep(double max) {
    final raw = max / 4;
    final mag = math.pow(10, (math.log(raw) / math.ln10).floor()).toDouble();
    final f = raw / mag;
    final nice = f <= 1 ? 1 : f <= 2 ? 2 : f <= 2.5 ? 2.5 : f <= 5 ? 5 : 10;
    return nice * mag;
  }

  @override
  void paint(Canvas canvas, Size size) {
    final n = labels.length;
    if (n == 0) return;
    var maxV = 0.0;
    for (final s in series) {
      for (final v in s) {
        maxV = math.max(maxV, v);
      }
    }
    final step = maxV <= 0 ? 1.0 : _niceStep(maxV);
    final top = step * math.max(1, (maxV / step).ceil());
    final ticks = [for (var v = 0.0; v <= top + 1e-6; v += step) v];
    final yLabels = [for (final t in ticks) _tp(compactInr(t))];
    final left = yLabels.map((t) => t.width).reduce(math.max) + 8;
    final xLabelH = _tp('0').height + 6;
    final plot = Rect.fromLTRB(left, 6, size.width - 4, size.height - xLabelH);
    double y(double v) => plot.bottom - v / top * plot.height;

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var i = 0; i < ticks.length; i++) {
      final yy = y(ticks[i]);
      canvas.drawLine(Offset(plot.left, yy), Offset(plot.right, yy), gridPaint);
      yLabels[i].paint(canvas, Offset(left - 6 - yLabels[i].width, yy - yLabels[i].height / 2));
    }

    final slot = plot.width / n;
    if (line) {
      for (var s = 0; s < series.length; s++) {
        final p = Paint()
          ..color = colors[s]
          ..strokeWidth = 2.5
          ..style = PaintingStyle.stroke
          ..strokeJoin = StrokeJoin.round;
        final path = Path();
        for (var i = 0; i < series[s].length && i < n; i++) {
          final o = Offset(plot.left + slot * (i + .5), y(series[s][i]));
          i == 0 ? path.moveTo(o.dx, o.dy) : path.lineTo(o.dx, o.dy);
          if (n <= 40) canvas.drawCircle(o, 3, Paint()..color = colors[s]);
        }
        canvas.drawPath(path, p);
      }
    } else {
      final groupW = slot * (n > 20 ? .8 : .65);
      final barW = groupW / series.length;
      for (var s = 0; s < series.length; s++) {
        final paint = Paint()..color = colors[s];
        for (var i = 0; i < series[s].length && i < n; i++) {
          final v = series[s][i];
          if (v <= 0) continue;
          final x = plot.left + slot * i + (slot - groupW) / 2 + barW * s;
          final r = Rect.fromLTRB(x, y(v), x + barW - (series.length > 1 ? 1 : 0), plot.bottom);
          canvas.drawRRect(
              RRect.fromRectAndCorners(r,
                  topLeft: Radius.circular(math.min(4, barW / 2)),
                  topRight: Radius.circular(math.min(4, barW / 2))),
              paint);
        }
      }
    }

    // x labels: skip so they don't overlap.
    final widest = labels.map((l) => _tp(l).width).reduce(math.max) + 8;
    final every = math.max(1, (widest / slot).ceil());
    for (var i = 0; i < n; i += every) {
      final t = _tp(labels[i]);
      t.paint(canvas, Offset(plot.left + slot * (i + .5) - t.width / 2, plot.bottom + 4));
    }
  }

  @override
  bool shouldRepaint(covariant _TrendPainter old) =>
      old.labels != labels || old.series != series || old.line != line || old.colors != colors;
}

/// Category share as a donut, with a legend.
class DonutChart extends StatelessWidget {
  const DonutChart({super.key, required this.values, this.maxSlices = 7});

  /// Category → amount, any order.
  final Map<String, double> values;
  final int maxSlices;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final sorted = values.entries.where((e) => e.value > 0).toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    final slices = <(String, double, Color)>[
      for (final e in sorted.take(maxSlices)) (e.key, e.value, categoryStyle(e.key).color),
      if (sorted.length > maxSlices)
        ('Other', sorted.skip(maxSlices).fold(0.0, (s, e) => s + e.value), theme.colorScheme.outline),
    ];
    final total = slices.fold(0.0, (s, e) => s + e.$2);
    final donut = SizedBox(
      width: 150,
      height: 150,
      child: CustomPaint(
        painter: _DonutPainter([for (final s in slices) (s.$2, s.$3)], theme.colorScheme.surfaceContainerHighest),
        child: Center(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text('Total', style: theme.textTheme.labelSmall),
            Text(compactInr(total), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
          ]),
        ),
      ),
    );
    final legend = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final s in slices)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 3),
          child: Row(children: [
            Container(width: 10, height: 10, decoration: BoxDecoration(color: s.$3, shape: BoxShape.circle)),
            const SizedBox(width: 8),
            Expanded(child: Text(s.$1, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall)),
            Text(total == 0 ? '' : pct(s.$2 / total * 100),
                style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700)),
          ]),
        ),
    ]);
    return LayoutBuilder(
      builder: (context, c) => c.maxWidth < 360
          ? Column(children: [donut, const SizedBox(height: 12), legend])
          : Row(children: [donut, const SizedBox(width: 20), Expanded(child: legend)]),
    );
  }
}

class _DonutPainter extends CustomPainter {
  _DonutPainter(this.slices, this.track);
  final List<(double, Color)> slices;
  final Color track;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.shortestSide * .16;
    final rect = Rect.fromCircle(center: size.center(Offset.zero), radius: size.shortestSide / 2 - stroke / 2);
    final total = slices.fold(0.0, (s, e) => s + e.$1);
    final base = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = stroke;
    if (total <= 0) {
      canvas.drawArc(rect, 0, math.pi * 2, false, base..color = track);
      return;
    }
    var start = -math.pi / 2;
    for (final s in slices) {
      final sweep = s.$1 / total * math.pi * 2;
      canvas.drawArc(rect, start, math.max(0, sweep - (slices.length > 1 ? .02 : 0)), false, base..color = s.$2);
      start += sweep;
    }
  }

  @override
  bool shouldRepaint(covariant _DonutPainter old) => old.slices != slices;
}

/// Two bars per category: the main period and the one it is compared with.
class CompareBars extends StatelessWidget {
  const CompareBars({
    super.key,
    required this.categories,
    required this.a,
    required this.b,
    required this.colors,
  });

  final List<String> categories;
  final Map<String, double> a;
  final Map<String, double> b;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    var maxV = 0.0;
    for (final c in categories) {
      maxV = math.max(maxV, math.max(a[c] ?? 0, b[c] ?? 0));
    }
    Widget bar(double v, Color color) => LayoutBuilder(
          builder: (context, cons) => Row(children: [
            Container(
              height: 10,
              width: maxV == 0 ? 0 : math.max(2, cons.maxWidth * .72 * v / maxV),
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(5)),
            ),
            const SizedBox(width: 6),
            Flexible(child: Text(compactInr(v), style: theme.textTheme.labelSmall, maxLines: 1)),
          ]),
        );
    return Column(children: [
      for (final c in categories)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 6),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            SizedBox(
              width: 110,
              child: Text(c, maxLines: 2, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(children: [
                bar(a[c] ?? 0, colors[0]),
                const SizedBox(height: 3),
                bar(b[c] ?? 0, colors[1]),
              ]),
            ),
          ]),
        ),
    ]);
  }
}

/// A small, plain table: first column text, the rest right-aligned.
class SimpleTable extends StatelessWidget {
  const SimpleTable({super.key, required this.headers, required this.rows});
  final List<String> headers;
  final List<List<String>> rows;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final head = theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700);
    final body = theme.textTheme.bodySmall;
    Widget cell(String s, int i, TextStyle? st) => Padding(
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          child: Text(s, style: st, textAlign: i == 0 ? TextAlign.left : TextAlign.right),
        );
    return Table(
      columnWidths: {0: const FlexColumnWidth(1.6), for (var i = 1; i < headers.length; i++) i: const FlexColumnWidth()},
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      children: [
        TableRow(
          decoration: BoxDecoration(border: Border(bottom: BorderSide(color: theme.colorScheme.outlineVariant))),
          children: [for (var i = 0; i < headers.length; i++) cell(headers[i], i, head)],
        ),
        for (final r in rows) TableRow(children: [for (var i = 0; i < r.length; i++) cell(r[i], i, body)]),
      ],
    );
  }
}
