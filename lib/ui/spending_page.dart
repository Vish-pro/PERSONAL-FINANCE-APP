import 'package:material_ui/material_ui.dart';

import '../data/db.dart';
import '../logic/finance.dart';
import 'all_spending_page.dart';
import 'app_data.dart';
import 'format.dart';
import 'report_page.dart';
import 'widgets.dart';
import 'category_sheet.dart';

class SpendingPage extends StatefulWidget {
  const SpendingPage({super.key});

  @override
  State<SpendingPage> createState() => _SpendingPageState();
}

class _SpendingPageState extends State<SpendingPage> {
  Period _period = Period.of(PeriodKind.week, DateTime.now());

  String _label(Period p) => switch (p.kind) {
        PeriodKind.day => weekdayFmt.format(p.start),
        PeriodKind.week =>
          '${shortDayFmt.format(p.start)} – ${shortDayFmt.format(p.end.subtract(const Duration(days: 1)))}',
        PeriodKind.month => '${monthNames[p.start.month - 1]} ${p.start.year}',
      };

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context);
    final theme = Theme.of(context);
    final spend = spendByCategory(d.movements, _period);
    final cats = <String>{...spend.keys, ...d.budgets.keys}.toList()
      ..sort((a, b) => (spend[b] ?? 0).compareTo(spend[a] ?? 0));
    final total = spend.values.fold(0.0, (s, v) => s + v);
    final totalBudget =
        d.budgets.values.fold(0.0, (s, m) => s + budgetFor(m, _period));
    final latest = d.latestSpending(10);
    final txns = d.txns.where((t) => _period.contains(t.date)).toList().reversed.toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        Center(
          child: SegmentedButton<PeriodKind>(
            segments: const [
              ButtonSegment(value: PeriodKind.day, label: Text('Day')),
              ButtonSegment(value: PeriodKind.week, label: Text('Week')),
              ButtonSegment(value: PeriodKind.month, label: Text('Month')),
            ],
            selected: {_period.kind},
            onSelectionChanged: (s) =>
                setState(() => _period = Period.of(s.first, _period.start)),
          ),
        ),
        const SizedBox(height: 8),
        Row(children: [
          IconButton(
              tooltip: 'Previous',
              onPressed: () => setState(() => _period = _period.shift(-1)),
              icon: const Icon(Icons.chevron_left)),
          Expanded(
            child: TextButton(
              onPressed: () =>
                  setState(() => _period = Period.of(_period.kind, DateTime.now())),
              child: Text(_label(_period),
                  style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700)),
            ),
          ),
          IconButton(
              tooltip: 'Next',
              onPressed: () => setState(() => _period = _period.shift(1)),
              icon: const Icon(Icons.chevron_right)),
        ]),
        if (_period.kind == PeriodKind.week) ...[
          _WeekStrip(
            period: _period,
            movements: d.movements,
            onDay: (day) => setState(() => _period = Period.of(PeriodKind.day, day)),
          ),
          const SizedBox(height: 12),
        ],
        SectionCard(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Spent', style: theme.textTheme.bodyMedium),
            const SizedBox(height: 4),
            Text(inr(total),
                style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800)),
            if (totalBudget > 0) ...[
              const SizedBox(height: 10),
              ProgressLine(
                value: total / totalBudget,
                color: total > totalBudget ? theme.colorScheme.error : theme.colorScheme.primary,
              ),
              const SizedBox(height: 6),
              Text(
                total > totalBudget
                    ? '${inr(total - totalBudget)} over the budget of ${inr(totalBudget)}'
                    : '${inr(totalBudget - total)} left of ${inr(totalBudget)}',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ]),
        ),
        SectionTitle('Latest spending',
            trailing: TextButton(
              onPressed: () => Navigator.of(context)
                  .push(MaterialPageRoute<void>(builder: (_) => const AllSpendingPage())),
              child: const Text('View all'),
            )),
        if (latest.isEmpty)
          const SectionCard(child: EmptyHint('No spending yet.'))
        else
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: [for (final t in latest) TxnTile(txn: t)]),
          ),
        const SizedBox(height: 12),
        SectionCard(
          onTap: () => Navigator.of(context)
              .push(MaterialPageRoute<void>(builder: (_) => const ReportsPage())),
          child: Row(children: [
            Icon(Icons.insights, color: theme.colorScheme.primary),
            const SizedBox(width: 14),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Make a report', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                Text('Any categories, accounts and dates, compared with any period. Download as PDF or CSV.',
                    style: theme.textTheme.bodySmall),
              ]),
            ),
            const Icon(Icons.chevron_right),
          ]),
        ),
        SectionTitle('By category',
            trailing: TextButton.icon(
              onPressed: () => _editBudgets(context, d),
              icon: const Icon(Icons.tune, size: 18),
              label: const Text('Budgets'),
            )),
        if (cats.isEmpty)
          const SectionCard(child: EmptyHint('No spending in this period.'))
        else
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Column(children: [
              for (final c in cats)
                _CategoryRow(
                  category: c,
                  spent: spend[c] ?? 0,
                  budget: d.budgets[c] == null ? null : budgetFor(d.budgets[c]!, _period),
                  onTap: () => _editBudget(context, d, c),
                ),
            ]),
          ),
        SectionTitle('All entries in this period', trailing: Text('${txns.length}', style: theme.textTheme.bodySmall)),
        if (txns.isEmpty)
          const SectionCard(child: EmptyHint('Nothing recorded in this period.'))
        else
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: [for (final t in txns.take(200)) TxnTile(txn: t)]),
          ),
      ],
    );
  }

  Future<void> _editBudget(BuildContext context, AppData d, String category) async {
    final ctl = TextEditingController(
        text: d.budgets[category]?.toStringAsFixed(0) ?? '');
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text('Monthly budget: $category'),
        content: TextField(
          controller: ctl,
          autofocus: true,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: const InputDecoration(prefixText: '₹ ', hintText: 'Leave empty for none'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, ctl.text), child: const Text('Save')),
        ],
      ),
    );
    if (v == null) return;
    await d.db.setBudget(category, double.tryParse(v.replaceAll(',', '')));
  }

  Future<void> _editBudgets(BuildContext context, AppData d) async {
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          for (final c in d.categories.where(isSpendingCategory))
            ListTile(
              leading: CategoryAvatar(icon: categoryStyle(c).icon, color: categoryStyle(c).color, size: 32),
              title: Text(c),
              trailing: Text(d.budgets[c] == null ? 'No budget' : '${inr(d.budgets[c]!)}/month'),
              onTap: () => Navigator.pop(ctx, c),
            ),
        ],
      ),
    );
    if (picked != null && context.mounted) await _editBudget(context, d, picked);
  }
}

const monthNames = <String>[
  'January', 'February', 'March', 'April', 'May', 'June',
  'July', 'August', 'September', 'October', 'November', 'December',
];

class _WeekStrip extends StatelessWidget {
  const _WeekStrip({required this.period, required this.movements, required this.onDay});
  final Period period;
  final List<Movement> movements;
  final ValueChanged<DateTime> onDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final today = dayOf(DateTime.now());
    final days = [for (var i = 0; i < 7; i++) DateTime(period.start.year, period.start.month, period.start.day + i)];
    final totals = [
      for (final day in days)
        spendByCategory(movements, Period.of(PeriodKind.day, day)).values.fold(0.0, (s, v) => s + v)
    ];
    final maxT = totals.fold(0.0, (a, b) => a > b ? a : b);
    const letters = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
    return Row(children: [
      for (var i = 0; i < 7; i++)
        Expanded(
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 3),
            child: Material(
              color: days[i] == today ? theme.colorScheme.primaryContainer : theme.cardTheme.color,
              borderRadius: BorderRadius.circular(16),
              child: InkWell(
                borderRadius: BorderRadius.circular(16),
                onTap: () => onDay(days[i]),
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  child: Column(children: [
                    Text(letters[i], style: theme.textTheme.labelSmall),
                    Text('${days[i].day}', style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    const SizedBox(height: 6),
                    SizedBox(
                      height: 30,
                      child: Align(
                        alignment: Alignment.bottomCenter,
                        child: Container(
                          width: 8,
                          height: maxT == 0 ? 2 : 2 + 28 * totals[i] / maxT,
                          decoration: BoxDecoration(
                              color: theme.colorScheme.primary,
                              borderRadius: BorderRadius.circular(4)),
                        ),
                      ),
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      child: Text(totals[i] == 0 ? '–' : inr(totals[i]),
                          style: theme.textTheme.labelSmall),
                    ),
                  ]),
                ),
              ),
            ),
          ),
        ),
    ]);
  }
}

class _CategoryRow extends StatelessWidget {
  const _CategoryRow({required this.category, required this.spent, required this.budget, required this.onTap});
  final String category;
  final double spent;
  final double? budget;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = categoryStyle(category);
    final over = budget != null && spent > budget!;
    return InkWell(
      onTap: onTap,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
        child: Row(children: [
          CategoryAvatar(icon: style.icon, color: style.color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(
                    child: Text(category,
                        style: theme.textTheme.bodyMedium?.copyWith(fontWeight: FontWeight.w600))),
                Text(inr(spent), style: const TextStyle(fontWeight: FontWeight.w700)),
              ]),
              const SizedBox(height: 6),
              if (budget != null && budget! > 0) ...[
                ProgressLine(
                    value: spent / budget!,
                    color: over ? theme.colorScheme.error : style.color,
                    height: 8),
                const SizedBox(height: 2),
                Text(
                  over ? '${inr(spent - budget!)} over ${inr(budget!)}' : '${inr(budget! - spent)} left of ${inr(budget!)}',
                  style: theme.textTheme.bodySmall?.copyWith(color: over ? theme.colorScheme.error : null),
                ),
              ] else
                Text('No budget set', style: theme.textTheme.bodySmall),
            ]),
          ),
        ]),
      ),
    );
  }
}

class TxnTile extends StatelessWidget {
  const TxnTile({super.key, required this.txn});
  final Txn txn;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final style = categoryStyle(txn.category);
    final isIn = txn.credit > 0 && txn.debit == 0;
    final amount = isIn ? txn.credit : txn.debit;
    return ListTile(
      leading: CategoryAvatar(icon: style.icon, color: style.color, size: 36),
      title: Text(txn.description.isEmpty ? txn.category : txn.description,
          maxLines: 1, overflow: TextOverflow.ellipsis),
      subtitle: Text(
        '${shortDayFmt.format(txn.date)} · ${txn.account}${txn.synced ? '' : ' · not synced yet'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Text(
        '${isIn ? '+' : '−'}${inr(amount, paise: true)}',
        style: TextStyle(
          fontWeight: FontWeight.w700,
          color: isIn ? const Color(0xFF2E9E6A) : theme.colorScheme.onSurface,
        ),
      ),
      onTap: () => showCategorySheet(context, txn),
      onLongPress: txn.synced
          ? null
          : () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (ctx) => AlertDialog(
                  title: const Text('Delete this entry?'),
                  content: const Text('It hasn\'t been synced to the sheet yet, so it will be removed from this device only.'),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Keep')),
                    FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Delete')),
                  ],
                ),
              );
              if (ok == true && context.mounted) await AppScope.of(context).deletePending(txn);
            },
    );
  }
}
