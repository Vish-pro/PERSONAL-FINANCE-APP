import 'package:material_ui/material_ui.dart';

import '../data/db.dart';
import '../logic/report.dart';
import 'app_data.dart';
import 'format.dart';
import 'report_page.dart';
import 'spending_page.dart' show TxnTile, monthNames;
import 'widgets.dart';

/// Every expense, month by month, each month split by category.
class AllSpendingPage extends StatefulWidget {
  const AllSpendingPage({super.key});

  @override
  State<AllSpendingPage> createState() => _AllSpendingPageState();
}

class _AllSpendingPageState extends State<AllSpendingPage> {
  String? _category;

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context);
    final theme = Theme.of(context);
    final items = _category == null ? d.spend : d.spend.where((i) => i.category == _category).toList();
    final months = byMonth(items);
    final cats = {for (final i in d.spend) i.category}.toList()..sort();

    return Scaffold(
      appBar: AppBar(
        title: const Text('All spending'),
        actions: [
          TextButton.icon(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => const ReportsPage())),
            icon: const Icon(Icons.insights),
            label: const Text('Reports'),
          ),
        ],
      ),
      body: ListView.builder(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 48),
        itemCount: months.length + 1,
        itemBuilder: (context, index) {
          if (index == 0) {
            return SizedBox(
              height: 48,
              child: ListView(scrollDirection: Axis.horizontal, children: [
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: ChoiceChip(
                    label: const Text('All'),
                    selected: _category == null,
                    onSelected: (_) => setState(() => _category = null),
                  ),
                ),
                for (final c in cats)
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(c),
                      selected: _category == c,
                      onSelected: (s) => setState(() => _category = s ? c : null),
                    ),
                  ),
              ]),
            );
          }
          final m = months[index - 1];
          final byCat = m.byCategory;
          final total = m.total;
          return Padding(
            padding: const EdgeInsets.only(top: 12),
            child: SectionCard(
              padding: const EdgeInsets.fromLTRB(16, 14, 8, 4),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Expanded(
                    child: Text('${monthNames[m.month.month - 1]} ${m.month.year}',
                        style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
                  ),
                  Text(inr(total), style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
                  IconButton(
                    tooltip: 'Report for this month',
                    icon: const Icon(Icons.insights),
                    onPressed: () => openReport(
                      context,
                      ReportSpec(
                        preset: RangePreset.custom,
                        customRange: DateSpan(m.month, DateTime(m.month.year, m.month.month + 1)),
                        compare: CompareMode.previous,
                        categories: {?_category},
                      ),
                    ),
                  ),
                ]),
                const SizedBox(height: 6),
                Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Column(children: [
                    for (final e in byCat.entries)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 4),
                        child: Row(children: [
                          CategoryAvatar(icon: categoryStyle(e.key).icon, color: categoryStyle(e.key).color, size: 28),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              Row(children: [
                                Expanded(child: Text(e.key, style: theme.textTheme.bodySmall)),
                                Text('${inr(e.value)} · ${total <= 0 ? '' : pct(e.value / total * 100)}',
                                    style: theme.textTheme.bodySmall?.copyWith(fontWeight: FontWeight.w700)),
                              ]),
                              const SizedBox(height: 3),
                              ProgressLine(
                                  value: total <= 0 ? 0 : e.value / total,
                                  color: categoryStyle(e.key).color,
                                  height: 6),
                            ]),
                          ),
                        ]),
                      ),
                  ]),
                ),
                Theme(
                  data: theme.copyWith(dividerColor: Colors.transparent),
                  child: ExpansionTile(
                    tilePadding: const EdgeInsets.only(right: 8),
                    title: Text('${m.items.length} ${m.items.length == 1 ? 'entry' : 'entries'}',
                        style: theme.textTheme.bodyMedium),
                    children: [
                      for (final i in m.items)
                        if (i.ref is Txn) TxnTile(txn: i.ref! as Txn),
                    ],
                  ),
                ),
              ]),
            ),
          );
        },
      ),
    );
  }
}
