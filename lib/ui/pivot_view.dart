import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../data/db.dart';
import '../logic/report.dart';
import 'charts.dart';
import 'format.dart';
import 'spending_page.dart' show TxnTile;

const pivotPalette = <Color>[
  Color(0xFF3F6FD8), Color(0xFF2FB38A), Color(0xFFF2A03D), Color(0xFFE5677A),
  Color(0xFF8E6CEF), Color(0xFF29B6C9), Color(0xFF9AA3AF),
];

String pivotValueText(double v, PivotValue kind) =>
    kind == PivotValue.count ? v.toStringAsFixed(0) : inr(v);

/// Columns shown in the chart: the first few, the rest summed as "Rest".
const _chartCols = 6;

/// The pivot drawn as a chart: a trend when rows are dates, else bars.
class PivotChart extends StatelessWidget {
  const PivotChart({super.key, required this.pivot, this.line = false});
  final PivotResult pivot;
  final bool line;

  @override
  Widget build(BuildContext context) {
    final p = pivot;
    final theme = Theme.of(context);
    if (p.rows.isEmpty) return const SizedBox.shrink();
    final cols = p.cols.take(_chartCols).toList();
    final rest = p.cols.skip(_chartCols).toList();
    double v(String row, List<PivotHeader> group) {
      if (p.value == PivotValue.average) {
        var sum = 0.0;
        var n = 0;
        for (final c in group) {
          final cell = p.cell(row, c.key);
          sum += cell?.sum ?? 0;
          n += cell?.count ?? 0;
        }
        return n == 0 ? 0 : sum / n;
      }
      return group.fold(0.0, (s, c) => s + (p.cell(row, c.key)?.value(p.value) ?? 0));
    }

    final legend = p.cols.isEmpty
        ? const <Widget>[]
        : [
            const SizedBox(height: 8),
            Wrap(spacing: 14, runSpacing: 4, children: [
              for (var i = 0; i < cols.length; i++) _key(theme, cols[i].label, pivotPalette[i]),
              if (rest.isNotEmpty) _key(theme, '${rest.length} more', pivotPalette.last),
            ]),
          ];

    if (isTimeField(p.rowsField)) {
      final series = p.cols.isEmpty
          ? [
              [for (final r in p.rows) p.rowValue(r.key)]
            ]
          : [
              for (final c in cols) [for (final r in p.rows) v(r.key, [c])],
              if (rest.isNotEmpty) [for (final r in p.rows) v(r.key, rest)],
            ];
      return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TrendChart(
          labels: [for (final r in p.rows) _short(r.label)],
          series: series,
          colors: p.cols.isEmpty ? [pivotPalette.first] : [for (var i = 0; i < series.length; i++) i < cols.length ? pivotPalette[i] : pivotPalette.last],
          line: line,
        ),
        ...legend,
      ]);
    }

    // Horizontal bars, stacked by column (sum and count only).
    final shown = p.rows.take(15).toList();
    final maxV = shown.map((r) => p.rowValue(r.key)).fold(0.0, math.max);
    final stack = p.cols.isNotEmpty && p.value != PivotValue.average;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      for (final r in shown)
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Row(children: [
            SizedBox(
              width: 120,
              child: Text(r.label, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: LayoutBuilder(builder: (context, c) {
                final w = c.maxWidth * .7;
                final total = p.rowValue(r.key);
                final segs = stack
                    ? [
                        for (var i = 0; i < cols.length; i++) (v(r.key, [cols[i]]), pivotPalette[i]),
                        if (rest.isNotEmpty) (v(r.key, rest), pivotPalette.last),
                      ]
                    : [(total, pivotPalette.first)];
                return Row(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(4),
                    child: Row(children: [
                      for (final (val, color) in segs)
                        if (val > 0 && maxV > 0) Container(width: math.max(1, w * val / maxV), height: 12, color: color),
                    ]),
                  ),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      p.value == PivotValue.count ? total.toStringAsFixed(0) : compactInr(total),
                      style: theme.textTheme.labelSmall,
                      maxLines: 1,
                    ),
                  ),
                ]);
              }),
            ),
          ]),
        ),
      if (p.rows.length > shown.length)
        Text('Top 15 of ${p.rows.length}. The table has them all.', style: theme.textTheme.bodySmall),
      if (stack) ...legend,
    ]);
  }

  static String _short(String label) {
    final parts = label.split(' ');
    // "Jun 2026" → "Jun '26", "8 Jun 2026" → "8 Jun"
    if (parts.length == 2) return "${parts[0]} '${parts[1].substring(2)}";
    if (parts.length == 3) return '${parts[0]} ${parts[1]}';
    return label;
  }

  Widget _key(ThemeData theme, String label, Color color) => Row(mainAxisSize: MainAxisSize.min, children: [
        Container(width: 10, height: 10, decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(3))),
        const SizedBox(width: 6),
        Text(label, style: theme.textTheme.bodySmall),
      ]);
}

/// The pivot as a table. Tap any number to see the entries behind it.
class PivotTable extends StatefulWidget {
  const PivotTable({super.key, required this.pivot});
  final PivotResult pivot;

  @override
  State<PivotTable> createState() => _PivotTableState();
}

class _PivotTableState extends State<PivotTable> {
  int _shown = 30;

  @override
  void didUpdateWidget(covariant PivotTable old) {
    super.didUpdateWidget(old);
    if (old.pivot.rowsField != widget.pivot.rowsField) _shown = 30;
  }

  @override
  Widget build(BuildContext context) {
    final p = widget.pivot;
    final theme = Theme.of(context);
    final head = theme.textTheme.labelMedium?.copyWith(fontWeight: FontWeight.w700);
    final body = theme.textTheme.bodySmall;
    final bold = body?.copyWith(fontWeight: FontWeight.w700);
    final hasCols = p.cols.isNotEmpty;
    final rows = p.rows.take(_shown).toList();

    Widget cell(String text, {TextStyle? style, bool left = false, PivotCell? source, String? title}) {
      final child = Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
        child: Text(text, style: style ?? body, textAlign: left ? TextAlign.left : TextAlign.right, maxLines: 2, overflow: TextOverflow.ellipsis),
      );
      if (source == null || source.count == 0) return child;
      return InkWell(onTap: () => _showEntries(context, title!, source), child: child);
    }

    String val(PivotCell? c) => c == null || c.count == 0 ? '–' : pivotValueText(c.value(p.value), p.value);
    final colLabel = pivotFieldLabels[p.rowsField]!;

    final table = Table(
      defaultColumnWidth: const FixedColumnWidth(104),
      columnWidths: const {0: FixedColumnWidth(150)},
      defaultVerticalAlignment: TableCellVerticalAlignment.middle,
      border: TableBorder(horizontalInside: BorderSide(color: theme.colorScheme.outlineVariant, width: .5)),
      children: [
        TableRow(
          decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest),
          children: [
            cell(colLabel, style: head, left: true),
            for (final c in p.cols) cell(c.label, style: head),
            cell(hasCols ? 'Total' : pivotValueLabels[p.value]!, style: head),
          ],
        ),
        for (final r in rows)
          TableRow(children: [
            cell(r.label, left: true),
            for (final c in p.cols)
              cell(val(p.cell(r.key, c.key)), source: p.cell(r.key, c.key), title: '${r.label} · ${c.label}'),
            cell(val(p.rowTotals[r.key]), style: hasCols ? bold : null, source: p.rowTotals[r.key], title: r.label),
          ]),
        TableRow(
          decoration: BoxDecoration(color: theme.colorScheme.surfaceContainerHighest.withValues(alpha: .5)),
          children: [
            cell('Total', style: bold, left: true),
            for (final c in p.cols) cell(val(p.colTotals[c.key]), style: bold, source: p.colTotals[c.key], title: c.label),
            cell(val(p.total), style: bold, source: p.total, title: 'Everything in this pivot'),
          ],
        ),
      ],
    );

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      SingleChildScrollView(scrollDirection: Axis.horizontal, child: table),
      if (p.rows.length > _shown)
        TextButton(
          onPressed: () => setState(() => _shown += 50),
          child: Text('Show more rows (${p.rows.length - _shown} left)'),
        ),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text('Tap a number to see the entries behind it.', style: theme.textTheme.bodySmall),
      ),
    ]);
  }

  void _showEntries(BuildContext context, String title, PivotCell c) {
    final items = [...c.items]..sort((a, b) => b.date.compareTo(a.date));
    showModalBottomSheet<void>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) => DraggableScrollableSheet(
        expand: false,
        initialChildSize: .7,
        maxChildSize: .95,
        builder: (ctx, scroll) => ListView(
          controller: scroll,
          children: [
            ListTile(
              title: Text(title, style: Theme.of(ctx).textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
              subtitle: Text('${c.count} ${c.count == 1 ? 'entry' : 'entries'} · ${inr(c.sum)}'
                  '${c.count > 1 ? ' · average ${inr(c.sum / c.count)}' : ''}'),
            ),
            const Divider(height: 1),
            for (final i in items)
              if (i.ref is Txn) TxnTile(txn: i.ref! as Txn),
          ],
        ),
      ),
    );
  }
}
