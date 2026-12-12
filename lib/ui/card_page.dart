import 'package:material_ui/material_ui.dart';

import '../data/db.dart';
import '../logic/finance.dart';
import 'app_data.dart';
import 'format.dart';
import 'overview_page.dart' show levelColor;
import 'spending_page.dart' show TxnTile;
import 'widgets.dart';

class CardPage extends StatelessWidget {
  const CardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context);
    final theme = Theme.of(context);
    final limit = d.cardLimit;
    final used = d.cardUsed;
    final warn = d.cardWarnPct;
    final level = limit == null ? CardLevel.ok : cardLevel(used, limit, warnPct: warn);
    final color = levelColor(level);
    final due = nextDueDate(DateTime.now(), d.cardDueDay);
    final daysToDue = due.difference(dayOf(DateTime.now())).inDays;
    final headroom = limit == null ? null : limit * warn / 100 - used;
    final cardTxns = d.cardAccount == null
        ? const <Txn>[]
        : d.txns.where((t) => t.account == d.cardAccount).toList().reversed.take(30).toList();

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: const LinearGradient(
              colors: [Color(0xFF1F2A44), Color(0xFF3A4D7A)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Expanded(
                child: Text(d.cardAccount ?? 'Credit card',
                    style: const TextStyle(color: Colors.white70, fontWeight: FontWeight.w600)),
              ),
              const Icon(Icons.credit_card, color: Colors.white70),
            ]),
            const SizedBox(height: 18),
            const Text('Used', style: TextStyle(color: Colors.white70)),
            Text(inr(used, paise: true),
                style: theme.textTheme.headlineMedium
                    ?.copyWith(color: Colors.white, fontWeight: FontWeight.w800)),
            const SizedBox(height: 14),
            if (limit != null) ...[
              ProgressLine(value: used / limit, color: color, marker: warn / 100),
              const SizedBox(height: 8),
              Text('${pct(used / limit * 100)} of ${inr(limit)} limit · line at ${warn.toStringAsFixed(0)}%',
                  style: const TextStyle(color: Colors.white70)),
            ] else
              const Text('Add your credit limit below to track the 30% line.',
                  style: TextStyle(color: Colors.white70)),
          ]),
        ),
        const SizedBox(height: 12),
        if (limit != null && level != CardLevel.ok)
          Card(
            color: color.withValues(alpha: 0.12),
            child: ListTile(
              leading: Icon(Icons.warning_amber_rounded, color: color),
              title: Text(level == CardLevel.over
                  ? 'You\'re above ${warn.toStringAsFixed(0)}% of your limit'
                  : 'You\'re close to ${warn.toStringAsFixed(0)}% of your limit'),
              subtitle: Text(level == CardLevel.over
                  ? 'Paying ${inr(-headroom!)} before the bill date (${d.cardBillDay}th) brings it back under.'
                  : 'About ${inr(headroom!)} of room left before you cross it.'),
            ),
          ),
        const SizedBox(height: 4),
        Row(children: [
          Expanded(
            child: _Stat(
              label: 'Available',
              value: limit == null ? '—' : inr(limit - used),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _Stat(
              label: 'Payment due',
              value: shortDayFmt.format(due),
              sub: daysToDue == 0 ? 'today' : 'in $daysToDue days',
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: _Stat(
              label: 'Room to ${warn.toStringAsFixed(0)}%',
              value: headroom == null ? '—' : inr(headroom < 0 ? 0 : headroom),
            ),
          ),
        ]),
        SectionTitle('Card details',
            trailing: TextButton.icon(
              onPressed: () => _edit(context, d),
              icon: const Icon(Icons.edit_outlined, size: 18),
              label: const Text('Edit'),
            )),
        SectionCard(
          padding: const EdgeInsets.symmetric(vertical: 4),
          child: Column(children: [
            ListTile(title: const Text('Credit limit'), trailing: Text(limit == null ? 'Not set' : inr(limit))),
            ListTile(title: const Text('Bill date'), trailing: Text('${d.cardBillDay}th of the month')),
            ListTile(title: const Text('Due date'), trailing: Text('${d.cardDueDay}th of the month')),
            ListTile(
              title: const Text('Used figure updated'),
              trailing: Text(d.cardUsedAt == null ? '—' : dayFmt.format(d.cardUsedAt!)),
            ),
          ]),
        ),
        const SectionTitle('Recent card transactions'),
        if (cardTxns.isEmpty)
          const SectionCard(child: EmptyHint('No card transactions yet.'))
        else
          SectionCard(
            padding: const EdgeInsets.symmetric(vertical: 4),
            child: Column(children: [for (final t in cardTxns) TxnTile(txn: t)]),
          ),
      ],
    );
  }

  Future<void> _edit(BuildContext context, AppData d) async {
    final limit = TextEditingController(text: d.cardLimit?.toStringAsFixed(0) ?? '');
    final used = TextEditingController(text: d.cardUsed.toStringAsFixed(2));
    final bill = TextEditingController(text: '${d.cardBillDay}');
    final due = TextEditingController(text: '${d.cardDueDay}');
    final warn = TextEditingController(text: d.cardWarnPct.toStringAsFixed(0));
    final ok = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Card details'),
        content: SingleChildScrollView(
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            _numField(limit, 'Credit limit', prefix: '₹ '),
            _numField(used, 'Spent and not yet paid', prefix: '₹ '),
            _numField(bill, 'Bill date (day of month)'),
            _numField(due, 'Due date (day of month)'),
            _numField(warn, 'Keep usage under (%)'),
          ]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, true), child: const Text('Save')),
        ],
      ),
    );
    if (ok != true) return;
    double? n(TextEditingController c) => double.tryParse(c.text.replaceAll(',', '').trim());
    await d.db.setSetting(SettingKey.cardLimit, n(limit)?.toString());
    final u = n(used);
    if (u != null && (u - d.cardUsed).abs() >= 0.005) await d.setCardUsed(u);
    int? day(TextEditingController c) {
      final v = int.tryParse(c.text.trim());
      return v == null || v < 1 || v > 31 ? null : v;
    }

    await d.db.setSetting(SettingKey.cardBillDay, day(bill)?.toString());
    await d.db.setSetting(SettingKey.cardDueDay, day(due)?.toString());
    final w = n(warn);
    await d.db.setSetting(SettingKey.cardWarnPct, w == null || w <= 0 || w > 100 ? null : w.toString());
  }

  Widget _numField(TextEditingController c, String label, {String? prefix}) => Padding(
        padding: const EdgeInsets.only(bottom: 12),
        child: TextField(
          controller: c,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: InputDecoration(labelText: label, prefixText: prefix),
        ),
      );
}

class _Stat extends StatelessWidget {
  const _Stat({required this.label, required this.value, this.sub});
  final String label;
  final String value;
  final String? sub;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SectionCard(
      padding: const EdgeInsets.all(14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: theme.textTheme.bodySmall, maxLines: 1, overflow: TextOverflow.ellipsis),
        const SizedBox(height: 4),
        FittedBox(
          child: Text(value, style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800)),
        ),
        if (sub != null) Text(sub!, style: theme.textTheme.bodySmall),
      ]),
    );
  }
}
