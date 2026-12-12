import 'package:drift/drift.dart' show Value;
import 'package:material_ui/material_ui.dart';

import '../data/db.dart';
import 'app_data.dart';
import 'format.dart';
import 'widgets.dart';

class LoansPage extends StatelessWidget {
  const LoansPage({super.key});

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context);
    final theme = Theme.of(context);
    final active = d.loans.where((l) => l.amountLeft > 0).toList();
    final closed = d.loans.where((l) => l.amountLeft <= 0).toList();
    final monthly = active.fold(0.0, (s, l) => s + l.emi);
    final left = active.fold(0.0, (s, l) => s + l.amountLeft);

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        Row(children: [
          Expanded(child: _Big(label: 'EMIs each month', value: inr(monthly))),
          const SizedBox(width: 12),
          Expanded(child: _Big(label: 'Left to pay', value: inr(left))),
        ]),
        SectionTitle('Active',
            trailing: TextButton.icon(
              onPressed: () => editLoan(context, d, null),
              icon: const Icon(Icons.add, size: 18),
              label: const Text('Add loan'),
            )),
        if (active.isEmpty)
          const SectionCard(child: EmptyHint('No active loans.', icon: Icons.celebration_outlined))
        else
          ...active.map((l) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _LoanCard(loan: l),
              )),
        if (closed.isNotEmpty) ...[
          const SectionTitle('Closed'),
          ...closed.map((l) => Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: _LoanCard(loan: l),
              )),
        ],
        if (d.loans.any((l) => l.fromSheet))
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Loans from your sheet refresh on every sync. Edit those in the EMI tab.',
                style: theme.textTheme.bodySmall),
          ),
      ],
    );
  }
}

class _Big extends StatelessWidget {
  const _Big({required this.label, required this.value});
  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SectionCard(
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(label, style: theme.textTheme.bodySmall),
        const SizedBox(height: 4),
        FittedBox(
            child: Text(value, style: theme.textTheme.headlineSmall?.copyWith(fontWeight: FontWeight.w800))),
      ]),
    );
  }
}

class _LoanCard extends StatelessWidget {
  const _LoanCard({required this.loan});
  final Loan loan;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final done = loan.amountLeft <= 0;
    final progress = loan.tenure == 0 ? 0.0 : loan.paid / loan.tenure;
    final color = done ? const Color(0xFF2E9E6A) : theme.colorScheme.primary;
    return SectionCard(
      onTap: loan.fromSheet ? null : () => editLoan(context, AppScope.of(context), loan),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          CategoryAvatar(icon: done ? Icons.check : Icons.event_repeat, color: color),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(loan.name, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
              Text([if (loan.lender.isNotEmpty) loan.lender, '${inr(loan.emi)} a month'].join(' · '),
                  style: theme.textTheme.bodySmall),
            ]),
          ),
          if (loan.status.isNotEmpty) Chip(label: Text(loan.status), visualDensity: VisualDensity.compact),
        ]),
        const SizedBox(height: 14),
        ProgressLine(value: progress, color: color),
        const SizedBox(height: 8),
        Row(children: [
          Expanded(child: Text('${loan.paid} of ${loan.tenure} EMIs paid · ${inr(loan.amountPaid)}')),
          Text(done ? 'Done' : '${inr(loan.amountLeft)} left',
              style: const TextStyle(fontWeight: FontWeight.w700)),
        ]),
        if (!done && loan.nextDue != null)
          Padding(
            padding: const EdgeInsets.only(top: 4),
            child: Text('Next EMI ${dayFmt.format(loan.nextDue!)}', style: theme.textTheme.bodySmall),
          ),
      ]),
    );
  }
}

/// Add or edit a loan kept only in the app (sheet loans are read-only here).
Future<void> editLoan(BuildContext context, AppData d, Loan? loan) async {
  final name = TextEditingController(text: loan?.name ?? '');
  final lender = TextEditingController(text: loan?.lender ?? '');
  final emi = TextEditingController(text: loan?.emi.toStringAsFixed(0) ?? '');
  final tenure = TextEditingController(text: loan?.tenure.toString() ?? '');
  final paid = TextEditingController(text: loan?.paid.toString() ?? '0');
  final action = await showDialog<String>(
    context: context,
    builder: (ctx) => AlertDialog(
      title: Text(loan == null ? 'Add loan' : 'Edit loan'),
      content: SingleChildScrollView(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          for (final (c, label, numeric) in [
            (name, 'Name', false),
            (lender, 'Lender', false),
            (emi, 'EMI (₹)', true),
            (tenure, 'Number of EMIs', true),
            (paid, 'EMIs paid so far', true),
          ])
            Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: TextField(
                controller: c,
                keyboardType: numeric ? TextInputType.number : TextInputType.text,
                decoration: InputDecoration(labelText: label),
              ),
            ),
        ]),
      ),
      actions: [
        if (loan != null)
          TextButton(onPressed: () => Navigator.pop(ctx, 'delete'), child: const Text('Delete')),
        TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
        FilledButton(onPressed: () => Navigator.pop(ctx, 'save'), child: const Text('Save')),
      ],
    ),
  );
  if (action == 'delete' && loan != null) {
    await d.db.deleteLoan(loan.id);
    return;
  }
  if (action != 'save') return;
  final e = double.tryParse(emi.text.replaceAll(',', ''));
  final t = int.tryParse(tenure.text);
  final p = int.tryParse(paid.text) ?? 0;
  if (name.text.trim().isEmpty || e == null || t == null || t <= 0) {
    if (context.mounted) {
      ScaffoldMessenger.of(context)
          .showSnackBar(const SnackBar(content: Text('Name, EMI and number of EMIs are needed.')));
    }
    return;
  }
  final paidN = p.clamp(0, t);
  await d.db.upsertLoan(LoansCompanion(
    id: loan == null ? const Value.absent() : Value(loan.id),
    name: Value(name.text.trim()),
    lender: Value(lender.text.trim()),
    principal: Value(e * t),
    emi: Value(e),
    tenure: Value(t),
    paid: Value(paidN),
    amountPaid: Value(e * paidN),
    amountLeft: Value(e * (t - paidN)),
    status: Value(paidN >= t ? 'Closed' : 'Active'),
    fromSheet: const Value(false),
  ));
}
