import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../logic/finance.dart';
import 'app_data.dart';
import 'format.dart';

Future<void> showAddEntry(BuildContext context) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => const _AddEntry(),
    );

class _AddEntry extends StatefulWidget {
  const _AddEntry();

  @override
  State<_AddEntry> createState() => _AddEntryState();
}

class _AddEntryState extends State<_AddEntry> {
  final _form = GlobalKey<FormState>();
  final _amount = TextEditingController();
  final _desc = TextEditingController();
  final _newAccount = TextEditingController();
  bool _isIn = false;
  DateTime _date = dayOf(DateTime.now());
  String? _account;
  String _category = defaultSpendCategories.first;
  bool _categoryPicked = false;
  bool _suggested = false;
  bool _saving = false;

  /// Picks the category from the sheet's rules while the user hasn't chosen one.
  void _suggest(AppData d) {
    if (_categoryPicked) return;
    final amount = double.tryParse(_amount.text.replaceAll(',', '')) ?? 0;
    final c = d.suggestCategory(_desc.text, debit: _isIn ? 0 : amount, credit: _isIn ? amount : 0);
    if (c != null && c != _category) {
      setState(() {
        _category = c;
        _suggested = true;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context);
    final accounts = [...d.bankAccounts, ?d.cardAccount];
    _account ??= accounts.isEmpty ? null : accounts.first;
    final categories = _isIn
        ? d.categories.where((c) => !isSpendingCategory(c)).toList()
        : d.categories;
    if (!categories.contains(_category) && !_suggested) _category = categories.first;
    final shown = categories.contains(_category) ? categories : [_category, ...categories];

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Form(
        key: _form,
        child: SingleChildScrollView(
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
            Text('Add entry', style: Theme.of(context).textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
            const SizedBox(height: 16),
            SegmentedButton<bool>(
              segments: const [
                ButtonSegment(value: false, label: Text('Money out'), icon: Icon(Icons.north_east)),
                ButtonSegment(value: true, label: Text('Money in'), icon: Icon(Icons.south_west)),
              ],
              selected: {_isIn},
              onSelectionChanged: (s) {
                setState(() {
                  _isIn = s.first;
                  _suggested = false;
                });
                _suggest(d);
              },
            ),
            const SizedBox(height: 16),
            TextFormField(
              controller: _amount,
              autofocus: true,
              keyboardType: const TextInputType.numberWithOptions(decimal: true),
              inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'[0-9.,]'))],
              decoration: const InputDecoration(labelText: 'Amount', prefixText: '₹ '),
              validator: (v) {
                final n = double.tryParse((v ?? '').replaceAll(',', ''));
                return n == null || n <= 0 ? 'Enter an amount above zero' : null;
              },
            ),
            const SizedBox(height: 12),
            TextFormField(
              controller: _desc,
              textCapitalization: TextCapitalization.sentences,
              decoration: const InputDecoration(labelText: 'Description'),
              validator: (v) => (v ?? '').trim().isEmpty ? 'Add a short description' : null,
              onChanged: (_) => _suggest(d),
            ),
            const SizedBox(height: 12),
            if (accounts.isEmpty)
              TextFormField(
                controller: _newAccount,
                decoration: const InputDecoration(
                    labelText: 'Account', hintText: 'For example: Bank Savings ••1234'),
                validator: (v) => (v ?? '').trim().isEmpty ? 'Name the account' : null,
              )
            else
              DropdownButtonFormField<String>(
                initialValue: _account,
                isExpanded: true,
                decoration: const InputDecoration(labelText: 'Account'),
                items: [
                  for (final a in accounts)
                    DropdownMenuItem(value: a, child: Text(a, overflow: TextOverflow.ellipsis)),
                ],
                onChanged: (v) => setState(() => _account = v),
              ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              key: ValueKey(_category),
              initialValue: _category,
              isExpanded: true,
              decoration: const InputDecoration(labelText: 'Category'),
              items: [
                for (final c in shown)
                  DropdownMenuItem(
                    value: c,
                    child: Row(children: [
                      Icon(categoryStyle(c).icon, size: 18, color: categoryStyle(c).color),
                      const SizedBox(width: 8),
                      Flexible(child: Text(c, overflow: TextOverflow.ellipsis)),
                    ]),
                  ),
              ],
              onChanged: (v) => setState(() {
                _category = v ?? _category;
                _categoryPicked = true;
                _suggested = false;
              }),
            ),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              icon: const Icon(Icons.calendar_today_outlined),
              label: Text(dayFmt.format(_date)),
              onPressed: () async {
                final picked = await showDatePicker(
                  context: context,
                  initialDate: _date,
                  firstDate: DateTime(2015),
                  lastDate: DateTime.now().add(const Duration(days: 1)),
                );
                if (picked != null) setState(() => _date = picked);
              },
            ),
            const SizedBox(height: 20),
            FilledButton(
              onPressed: _saving ? null : () => _save(d),
              style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(50)),
              child: Text(_saving ? 'Saving…' : 'Save'),
            ),
            const SizedBox(height: 6),
            Text('Saved on this device and added to your sheet on the next sync.',
                textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodySmall),
          ]),
        ),
      ),
    );
  }

  Future<void> _save(AppData d) async {
    if (!_form.currentState!.validate()) return;
    final account = _account ?? _newAccount.text.trim();
    if (account.isEmpty) return;
    setState(() => _saving = true);
    final amount = double.parse(_amount.text.replaceAll(',', ''));
    await d.addEntry(
      date: _date,
      account: account,
      description: _desc.text.trim(),
      category: _category,
      debit: _isIn ? 0 : amount,
      credit: _isIn ? amount : 0,
    );
    if (!mounted) return;
    Navigator.pop(context);
    // Push straight away when possible; stays queued if offline.
    d.sync.sync();
  }
}
