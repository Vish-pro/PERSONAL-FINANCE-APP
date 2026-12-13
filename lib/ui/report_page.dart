import 'package:material_ui/material_ui.dart';

import '../data/db.dart';
import '../logic/report.dart';
import 'app_data.dart';
import 'charts.dart';
import 'format.dart';
import 'pivot_view.dart';
import 'report_export.dart';
import 'report_tables.dart';
import 'spending_page.dart' show TxnTile;
import 'widgets.dart';

/// Recent and pinned reports, plus quick starts. Only the report settings
/// are kept; every report is worked out fresh when opened.
class ReportsPage extends StatelessWidget {
  const ReportsPage({super.key});

  static const _quick = <(String, IconData, ReportSpec)>[
    ('This month vs last month', Icons.compare_arrows, ReportSpec(compare: CompareMode.previous)),
    ('Last 6 months by month', Icons.bar_chart,
        ReportSpec(preset: RangePreset.last6Months, grouping: Grouping.month)),
    ('Where it went this year', Icons.donut_large, ReportSpec(preset: RangePreset.thisYear)),
    ('Last 3 months vs the 3 before', Icons.stacked_bar_chart,
        ReportSpec(preset: RangePreset.last3Months, compare: CompareMode.previous, grouping: Grouping.month)),
    ('Where I spend most, by shop', Icons.storefront_outlined,
        ReportSpec(preset: RangePreset.last3Months, pivotRows: PivotField.merchant)),
    ('Shops by month (pivot)', Icons.table_chart_outlined,
        ReportSpec(preset: RangePreset.last6Months, pivotRows: PivotField.merchant, pivotCols: PivotField.month)),
    ('Categories by month (pivot)', Icons.grid_on,
        ReportSpec(preset: RangePreset.last6Months, pivotRows: PivotField.category, pivotCols: PivotField.month)),
  ];

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context);
    final theme = Theme.of(context);
    final now = DateTime.now();
    final saved = d.savedReports;
    final names = merchantNamesOf(d);
    final pinned = saved.where((r) => r.pinned).toList();
    final recent = saved.where((r) => !r.pinned).toList();

    Widget savedTile(SavedReport s) => ListTile(
          leading: Icon(s.pinned ? Icons.push_pin : Icons.history),
          title: Text(reportTitle(s.spec, now, merchantNames: names), maxLines: 2, overflow: TextOverflow.ellipsis),
          subtitle: Text(s.pinned ? 'Pinned' : 'Opened ${shortDayFmt.format(s.usedAt)}'),
          onTap: () => openReport(context, s.spec),
          trailing: PopupMenuButton<String>(
            onSelected: (v) => v == 'pin'
                ? d.pinReport(s.spec, !s.pinned)
                : d.forgetReport(s.spec),
            itemBuilder: (_) => [
              PopupMenuItem(value: 'pin', child: Text(s.pinned ? 'Unpin' : 'Pin')),
              const PopupMenuItem(value: 'remove', child: Text('Remove from list')),
            ],
          ),
        );

    return Scaffold(
      appBar: AppBar(title: const Text('Reports')),
      floatingActionButton: FloatingActionButton.extended(
        onPressed: () => openReport(context, const ReportSpec()),
        icon: const Icon(Icons.add),
        label: const Text('New report'),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
        children: [
          Text('Pick any mix of categories, accounts and dates. Figures are worked out fresh '
              'each time from your latest data; only the report settings are kept on this device.',
              style: theme.textTheme.bodySmall),
          const SectionTitle('Quick start'),
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: [
              for (final (label, icon, spec) in _quick)
                ListTile(
                  leading: Icon(icon),
                  title: Text(label),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openReport(context, spec),
                ),
            ]),
          ),
          if (pinned.isNotEmpty) ...[
            const SectionTitle('Pinned'),
            SectionCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(children: [for (final s in pinned) savedTile(s)]),
            ),
          ],
          const SectionTitle('Recent'),
          if (recent.isEmpty)
            const SectionCard(child: EmptyHint('Reports you open show up here.'))
          else
            SectionCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(children: [for (final s in recent) savedTile(s)]),
            ),
        ],
      ),
    );
  }
}

Map<String, String> merchantNamesOf(AppData d) => {for (final i in d.spend) i.merchantKey: i.merchant};

void openReport(BuildContext context, ReportSpec spec) =>
    Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => ReportPage(initial: spec)));

class ReportPage extends StatefulWidget {
  const ReportPage({super.key, required this.initial});
  final ReportSpec initial;

  @override
  State<ReportPage> createState() => _ReportPageState();
}

class _ReportPageState extends State<ReportPage> {
  late ReportSpec _spec = widget.initial;
  bool _line = false;
  bool _pivotLine = false;
  bool _busy = false;
  int _showItems = 50;
  AppData? _data;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _data = AppScope.of(context);
  }

  @override
  void dispose() {
    // Keep the settings (never the figures) so the report can be reopened.
    _data?.recordReport(_spec);
    super.dispose();
  }

  void _set(ReportSpec s) => setState(() {
        _spec = s;
        _showItems = 50;
      });

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context);
    final theme = Theme.of(context);
    final now = DateTime.now();
    final result = runReport(d.spend, _spec, now);
    final pivot = runPivot(result.main.items, _spec);
    final title = reportTitle(_spec, now, merchantNames: merchantNamesOf(d));
    final pinned = d.savedReports.any((r) => r.pinned && r.spec == _spec);
    final colors = [theme.colorScheme.primary, theme.colorScheme.primary.withValues(alpha: 0.35)];
    final o = result.other;
    final trend = trendTable(result);
    final cats = categoryTable(result);
    final n = result.main.buckets.length;
    final labels = [
      for (var i = 0; i < (o == null ? n : (n > o.buckets.length ? n : o.buckets.length)); i++)
        i < n ? result.main.buckets[i].label : o!.buckets[i].label,
    ];

    return Scaffold(
      appBar: AppBar(
        title: const Text('Report'),
        actions: [
          IconButton(
            tooltip: pinned ? 'Unpin' : 'Pin',
            onPressed: () => d.pinReport(_spec, !pinned),
            icon: Icon(pinned ? Icons.push_pin : Icons.push_pin_outlined),
          ),
          PopupMenuButton<String>(
            tooltip: 'Download',
            enabled: !_busy,
            icon: _busy
                ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                : const Icon(Icons.download),
            onSelected: (v) => _export(v, result, pivot, title),
            itemBuilder: (_) => const [
              PopupMenuItem(value: 'pdf', child: ListTile(leading: Icon(Icons.picture_as_pdf_outlined), title: Text('PDF (charts + tables)'))),
              PopupMenuItem(value: 'pivot', child: ListTile(leading: Icon(Icons.grid_on), title: Text('CSV (pivot table)'))),
              PopupMenuItem(value: 'csv', child: ListTile(leading: Icon(Icons.table_view_outlined), title: Text('CSV (every entry)'))),
            ],
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 48),
        children: [
          _Filters(spec: _spec, data: d, onChanged: _set),
          const SizedBox(height: 12),
          Text(title, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          SectionCard(
            child: Row(children: [
              _Stat(label: spanLabel(result.main.span), value: inr(result.main.total), color: colors[0]),
              if (o != null) ...[
                _Stat(label: spanLabel(o.span), value: inr(o.total), color: colors[1]),
                _Stat(
                  label: 'Change',
                  value: changeText(result.main.total, o.total),
                  valueColor: result.main.total > o.total ? theme.colorScheme.error : const Color(0xFF2E9E6A),
                ),
              ] else
                _Stat(label: 'Entries', value: '${result.main.items.length}'),
            ]),
          ),
          SectionTitle('Pivot',
              trailing: isTimeField(pivot.rowsField)
                  ? SegmentedButton<bool>(
                      showSelectedIcon: false,
                      style: const ButtonStyle(visualDensity: VisualDensity.compact),
                      segments: const [
                        ButtonSegment(value: false, icon: Icon(Icons.bar_chart, size: 18)),
                        ButtonSegment(value: true, icon: Icon(Icons.show_chart, size: 18)),
                      ],
                      selected: {_pivotLine},
                      onSelectionChanged: (s) => setState(() => _pivotLine = s.first),
                    )
                  : null),
          SectionCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              _PivotControls(spec: _spec, onChanged: _set),
              const SizedBox(height: 14),
              if (pivot.rows.isEmpty)
                const EmptyHint('No spending matches these filters.')
              else ...[
                PivotChart(pivot: pivot, line: _pivotLine),
                const SizedBox(height: 14),
                PivotTable(pivot: pivot),
              ],
            ]),
          ),
          SectionTitle('Spending over time',
              trailing: SegmentedButton<bool>(
                showSelectedIcon: false,
                style: const ButtonStyle(visualDensity: VisualDensity.compact),
                segments: const [
                  ButtonSegment(value: false, icon: Icon(Icons.bar_chart, size: 18)),
                  ButtonSegment(value: true, icon: Icon(Icons.show_chart, size: 18)),
                ],
                selected: {_line},
                onSelectionChanged: (s) => setState(() => _line = s.first),
              )),
          SectionCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TrendChart(
                labels: labels,
                series: [
                  [for (final b in result.main.buckets) b.total],
                  if (o != null) [for (final b in o.buckets) b.total],
                ],
                colors: colors,
                line: _line,
              ),
              if (o != null) ...[const SizedBox(height: 8), _Legend(result: result, colors: colors)],
              const SizedBox(height: 12),
              _Collapsible(
                label: 'Table',
                child: SimpleTable(headers: trend.headers, rows: trend.rows),
              ),
            ]),
          ),
          const SectionTitle('By category'),
          SectionCard(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              if (result.main.byCategory.isEmpty)
                const EmptyHint('No spending matches these filters.')
              else
                DonutChart(values: result.main.byCategory),
              if (o != null && result.categories.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text('Compared by category', style: theme.textTheme.labelLarge),
                const SizedBox(height: 6),
                CompareBars(
                  categories: result.categories.take(12).toList(),
                  a: result.main.byCategory,
                  b: o.byCategory,
                  colors: colors,
                ),
                _Legend(result: result, colors: colors),
              ],
              const SizedBox(height: 12),
              SimpleTable(headers: cats.headers, rows: cats.rows),
            ]),
          ),
          SectionTitle('Entries in ${spanLabel(result.main.span)}',
              trailing: Text('${result.main.items.length}', style: theme.textTheme.bodySmall)),
          if (result.main.items.isEmpty)
            const SectionCard(child: EmptyHint('Nothing here.'))
          else
            SectionCard(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Column(children: [
                for (final i in result.main.items.take(_showItems))
                  if (i.ref is Txn) TxnTile(txn: i.ref! as Txn),
                if (result.main.items.length > _showItems)
                  TextButton(
                    onPressed: () => setState(() => _showItems += 100),
                    child: Text('Show more (${result.main.items.length - _showItems} left)'),
                  ),
              ]),
            ),
        ],
      ),
    );
  }

  Future<void> _export(String kind, ReportResult result, PivotResult pivot, String title) async {
    final messenger = ScaffoldMessenger.of(context);
    setState(() => _busy = true);
    try {
      final String? savedAt;
      if (kind == 'pdf') {
        final bytes = await buildReportPdf(result, title, line: _line, pivot: pivot);
        savedAt = await deliverFile(reportFileName(title, 'pdf'), bytes, 'application/pdf');
      } else if (kind == 'pivot') {
        savedAt = await deliverFile(reportFileName('$title pivot', 'csv'), csvBytes(pivotCsv(pivot)), 'text/csv');
      } else {
        savedAt = await deliverFile(reportFileName(title, 'csv'), csvBytes(reportCsv(result)), 'text/csv');
      }
      if (savedAt != null) messenger.showSnackBar(SnackBar(content: Text('Saved to $savedAt')));
    } catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Couldn\'t make the file: $e')));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, this.color, this.valueColor});
  final String label;
  final String value;
  final Color? color;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Expanded(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          if (color != null) ...[
            Container(width: 8, height: 8, decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
            const SizedBox(width: 6),
          ],
          Flexible(child: Text(label, style: theme.textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis)),
        ]),
        const SizedBox(height: 4),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(value,
              style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w800, color: valueColor)),
        ),
      ]),
    );
  }
}

class _Legend extends StatelessWidget {
  const _Legend({required this.result, required this.colors});
  final ReportResult result;
  final List<Color> colors;

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.bodySmall;
    Widget item(String l, Color c) => Row(mainAxisSize: MainAxisSize.min, children: [
          Container(width: 10, height: 10, decoration: BoxDecoration(color: c, borderRadius: BorderRadius.circular(3))),
          const SizedBox(width: 6),
          Text(l, style: style),
        ]);
    return Wrap(spacing: 16, runSpacing: 4, children: [
      item(spanLabel(result.main.span), colors[0]),
      if (result.other != null) item(spanLabel(result.other!.span), colors[1]),
    ]);
  }
}

class _Collapsible extends StatefulWidget {
  const _Collapsible({required this.label, required this.child});
  final String label;
  final Widget child;

  @override
  State<_Collapsible> createState() => _CollapsibleState();
}

class _CollapsibleState extends State<_Collapsible> {
  bool _open = false;

  @override
  Widget build(BuildContext context) => Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TextButton.icon(
          onPressed: () => setState(() => _open = !_open),
          icon: Icon(_open ? Icons.expand_less : Icons.expand_more),
          label: Text(_open ? 'Hide ${widget.label.toLowerCase()}' : 'Show ${widget.label.toLowerCase()}'),
        ),
        if (_open) widget.child,
      ]);
}

/// Rows, columns and values of the pivot.
class _PivotControls extends StatelessWidget {
  const _PivotControls({required this.spec, required this.onChanged});
  final ReportSpec spec;
  final ValueChanged<ReportSpec> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget menu<T>(String label, T value, List<T> options, String Function(T) name, ValueChanged<T> pick) =>
        PopupMenuButton<T>(
          onSelected: pick,
          itemBuilder: (_) => [
            for (final o in options) CheckedPopupMenuItem(value: o, checked: o == value, child: Text(name(o))),
          ],
          child: Chip(label: Text('$label: ${name(value)}')),
        );
    final rowFields = PivotField.values.where((f) => f != PivotField.none).toList();
    return Wrap(spacing: 8, runSpacing: 8, children: [
      menu<PivotField>('Rows', spec.pivotRows == PivotField.none ? PivotField.category : spec.pivotRows, rowFields,
          (f) => pivotFieldLabels[f]!, (f) => onChanged(spec.copyWith(pivotRows: f))),
      menu<PivotField>('Columns', spec.pivotCols, PivotField.values, (f) => pivotFieldLabels[f]!,
          (f) => onChanged(spec.copyWith(pivotCols: f))),
      menu<PivotValue>('Show', spec.pivotValue, PivotValue.values, (v) => pivotValueLabels[v]!,
          (v) => onChanged(spec.copyWith(pivotValue: v))),
    ]);
  }
}

/// The filter chips at the top of a report.
class _Filters extends StatelessWidget {
  const _Filters({required this.spec, required this.data, required this.onChanged});
  final ReportSpec spec;
  final AppData data;
  final ValueChanged<ReportSpec> onChanged;

  List<String> get _categories {
    final totals = <String, double>{};
    for (final i in data.spend) {
      totals.update(i.category, (v) => v + i.amount, ifAbsent: () => i.amount);
    }
    return totals.keys.toList()..sort((a, b) => totals[b]!.compareTo(totals[a]!));
  }

  List<String> get _accounts => {for (final i in data.spend) i.account}.toList()..sort();

  @override
  Widget build(BuildContext context) {
    final now = DateTime.now();
    final cmp = spec.comparison(now);
    String many(Set<String> s, String all, String noun) =>
        s.isEmpty ? all : s.length == 1 ? s.first : '${s.length} $noun';
    return Wrap(spacing: 8, runSpacing: 8, children: [
      ActionChip(
        avatar: const Icon(Icons.date_range, size: 18),
        label: Text(spec.preset == RangePreset.custom ? spanLabel(spec.range(now)) : rangePresetLabels[spec.preset]!),
        onPressed: () => _pickRange(context),
      ),
      ActionChip(
        avatar: const Icon(Icons.compare_arrows, size: 18),
        label: Text(cmp == null ? 'Compare: off' : 'vs ${spanLabel(cmp)}'),
        onPressed: () => _pickCompare(context),
      ),
      ActionChip(
        avatar: const Icon(Icons.category_outlined, size: 18),
        label: Text(many(spec.categories, 'All categories', 'categories')),
        onPressed: () async {
          final s = await _multiPick(context, 'Categories', _categories, spec.categories);
          if (s != null) onChanged(_copy(categories: s));
        },
      ),
      ActionChip(
        avatar: const Icon(Icons.storefront_outlined, size: 18),
        label: Text(spec.merchants.isEmpty
            ? 'All shops'
            : spec.merchants.length == 1
                ? (_merchantNames[spec.merchants.first] ?? spec.merchants.first)
                : '${spec.merchants.length} shops'),
        onPressed: () async {
          final s = await _pickMerchants(context);
          if (s != null) onChanged(_copy(merchants: s));
        },
      ),
      ActionChip(
        avatar: const Icon(Icons.search, size: 18),
        label: Text(spec.search.trim().isEmpty ? 'Search text' : '"${spec.search.trim()}"'),
        onPressed: () => _editSearch(context),
      ),
      ActionChip(
        avatar: const Icon(Icons.account_balance_wallet_outlined, size: 18),
        label: Text(many(spec.accounts, 'All accounts', 'accounts')),
        onPressed: () async {
          final s = await _multiPick(context, 'Accounts', _accounts, spec.accounts);
          if (s != null) onChanged(_copy(accounts: s));
        },
      ),
      PopupMenuButton<Grouping>(
        onSelected: (g) => onChanged(spec.copyWith(grouping: g)),
        itemBuilder: (_) => [
          for (final g in Grouping.values)
            CheckedPopupMenuItem(value: g, checked: g == spec.grouping, child: Text(_groupLabel(g))),
        ],
        child: Chip(
          avatar: const Icon(Icons.view_week_outlined, size: 18),
          label: Text('By ${_groupLabel(spec.grouping).toLowerCase()}'),
        ),
      ),
    ]);
  }

  static String _groupLabel(Grouping g) => switch (g) {
        Grouping.auto => 'Auto',
        Grouping.day => 'Day',
        Grouping.week => 'Week',
        Grouping.month => 'Month',
      };

  // copyWith can't clear a set to empty-by-null, so build directly.
  ReportSpec _copy({Set<String>? categories, Set<String>? accounts, Set<String>? merchants, String? search}) =>
      ReportSpec(
        categories: categories ?? spec.categories,
        accounts: accounts ?? spec.accounts,
        merchants: merchants ?? spec.merchants,
        search: search ?? spec.search,
        preset: spec.preset,
        customRange: spec.customRange,
        compare: spec.compare,
        compareRange: spec.compareRange,
        grouping: spec.grouping,
        pivotRows: spec.pivotRows,
        pivotCols: spec.pivotCols,
        pivotValue: spec.pivotValue,
      );

  Map<String, String> get _merchantNames => merchantNamesOf(data);

  Future<void> _editSearch(BuildContext context) async {
    final ctl = TextEditingController(text: spec.search);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Search descriptions'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          decoration: const InputDecoration(hintText: 'For example: swiggy, petrol, coffee'),
          onSubmitted: (t) => Navigator.pop(ctx, t),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, ''), child: const Text('Clear')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Apply')),
        ],
      ),
    );
    if (v != null) onChanged(_copy(search: v.trim()));
  }

  /// Searchable list of shops with what was spent at each, largest first.
  Future<Set<String>?> _pickMerchants(BuildContext context) {
    final totals = merchantTotals(data.spend);
    return showModalBottomSheet<Set<String>>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (ctx) {
        final picked = {...spec.merchants};
        var query = '';
        return StatefulBuilder(builder: (ctx, setSheet) {
          final q = query.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
          final shown = [
            for (final m in totals)
              if (q.isEmpty || m.key.contains(q) || picked.contains(m.key)) m,
          ];
          return SafeArea(
            child: SizedBox(
              height: MediaQuery.of(ctx).size.height * .8,
              child: Column(children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  child: Row(children: [
                    Expanded(child: Text('Shops and payees', style: Theme.of(ctx).textTheme.titleMedium)),
                    TextButton(onPressed: () => setSheet(picked.clear), child: const Text('All')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, picked), child: const Text('Done')),
                  ]),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
                  child: TextField(
                    decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Find a shop'),
                    onChanged: (t) => setSheet(() => query = t),
                  ),
                ),
                Expanded(
                  child: ListView.builder(
                    itemCount: shown.length,
                    itemBuilder: (ctx, i) {
                      final m = shown[i];
                      return CheckboxListTile(
                        value: picked.contains(m.key),
                        title: Text(m.name),
                        subtitle: Text('${inr(m.total)} · ${m.count} ${m.count == 1 ? 'entry' : 'entries'} in all'),
                        onChanged: (v) => setSheet(() => v == true ? picked.add(m.key) : picked.remove(m.key)),
                      );
                    },
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.all(8),
                  child: Text(picked.isEmpty ? 'None ticked means all.' : '${picked.length} ticked',
                      style: Theme.of(ctx).textTheme.bodySmall),
                ),
              ]),
            ),
          );
        });
      },
    );
  }

  Future<DateSpan?> _dates(BuildContext context, DateSpan? initial, String help) async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2000),
      lastDate: DateTime(DateTime.now().year + 1, 12, 31),
      initialDateRange: initial == null
          ? null
          : DateTimeRange(start: initial.start, end: initial.end.subtract(const Duration(days: 1))),
      helpText: help,
    );
    if (r == null) return null;
    final s = DateTime(r.start.year, r.start.month, r.start.day);
    return DateSpan(s, DateTime(r.end.year, r.end.month, r.end.day + 1));
  }

  Future<void> _pickRange(BuildContext context) async {
    final now = DateTime.now();
    final p = await showModalBottomSheet<RangePreset>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(shrinkWrap: true, children: [
        for (final p in RangePreset.values)
          ListTile(
            title: Text(rangePresetLabels[p]!),
            subtitle: p == RangePreset.custom ? null : Text(spanLabel(resolvePreset(p, now))),
            trailing: p == spec.preset ? const Icon(Icons.check) : null,
            onTap: () => Navigator.pop(ctx, p),
          ),
      ]),
    );
    if (p == null || !context.mounted) return;
    if (p == RangePreset.custom) {
      final span = await _dates(context, spec.range(now), 'Report dates');
      if (span != null) onChanged(spec.copyWith(preset: RangePreset.custom, customRange: span));
    } else {
      onChanged(spec.copyWith(preset: p));
    }
  }

  Future<void> _pickCompare(BuildContext context) async {
    final now = DateTime.now();
    final m = await showModalBottomSheet<CompareMode>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(shrinkWrap: true, children: [
        ListTile(
          title: const Text('No comparison'),
          trailing: spec.compare == CompareMode.none ? const Icon(Icons.check) : null,
          onTap: () => Navigator.pop(ctx, CompareMode.none),
        ),
        ListTile(
          title: const Text('The period before'),
          subtitle: Text(spanLabel(spec.range(now).previous())),
          trailing: spec.compare == CompareMode.previous ? const Icon(Icons.check) : null,
          onTap: () => Navigator.pop(ctx, CompareMode.previous),
        ),
        ListTile(
          title: const Text('Pick dates'),
          subtitle: const Text('Any period, for example the same month last year'),
          trailing: spec.compare == CompareMode.custom ? const Icon(Icons.check) : null,
          onTap: () => Navigator.pop(ctx, CompareMode.custom),
        ),
      ]),
    );
    if (m == null || !context.mounted) return;
    if (m == CompareMode.custom) {
      final span = await _dates(context, spec.compareRange ?? spec.range(now).previous(), 'Compare with');
      if (span != null) onChanged(spec.copyWith(compare: CompareMode.custom, compareRange: span));
    } else {
      onChanged(spec.copyWith(compare: m));
    }
  }

  Future<Set<String>?> _multiPick(BuildContext context, String title, List<String> options, Set<String> selected) =>
      showModalBottomSheet<Set<String>>(
        context: context,
        showDragHandle: true,
        isScrollControlled: true,
        builder: (ctx) {
          final picked = {...selected};
          return StatefulBuilder(
            builder: (ctx, setSheet) => SafeArea(
              child: ConstrainedBox(
                constraints: BoxConstraints(maxHeight: MediaQuery.of(ctx).size.height * .75),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: Row(children: [
                      Expanded(child: Text(title, style: Theme.of(ctx).textTheme.titleMedium)),
                      TextButton(
                        onPressed: () => setSheet(picked.clear),
                        child: const Text('All'),
                      ),
                      FilledButton(onPressed: () => Navigator.pop(ctx, picked), child: const Text('Done')),
                    ]),
                  ),
                  Flexible(
                    child: ListView(shrinkWrap: true, children: [
                      for (final o in options)
                        CheckboxListTile(
                          value: picked.contains(o),
                          title: Text(o),
                          secondary: title == 'Categories'
                              ? CategoryAvatar(icon: categoryStyle(o).icon, color: categoryStyle(o).color, size: 32)
                              : null,
                          onChanged: (v) => setSheet(() => v == true ? picked.add(o) : picked.remove(o)),
                        ),
                    ]),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(8),
                    child: Text(picked.isEmpty ? 'None ticked means all.' : '${picked.length} ticked',
                        style: Theme.of(ctx).textTheme.bodySmall),
                  ),
                ]),
              ),
            ),
          );
        },
      );
}
