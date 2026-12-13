import 'package:material_ui/material_ui.dart';

import '../data/db.dart';
import '../logic/rules.dart';
import 'app_data.dart';
import 'format.dart';

/// Lets the user change an entry's category, and optionally every entry
/// with the same payee (saved as a rule in the sheet's Rules tab).
Future<void> showCategorySheet(BuildContext context, Txn txn) => showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      builder: (_) => CategorySheet(txn: txn),
    );

class CategorySheet extends StatefulWidget {
  const CategorySheet({super.key, required this.txn});
  final Txn txn;

  @override
  State<CategorySheet> createState() => _CategorySheetState();
}

class _CategorySheetState extends State<CategorySheet> {
  late String _category = widget.txn.category;
  bool _all = true;
  bool _saving = false;

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context);
    final t = widget.txn;
    final theme = Theme.of(context);
    final payee = payeeOf(t.description);
    final others = d.samePayeeAs(t);
    final categories = {...d.categories, uncategorized, t.category}.toList()
      ..sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    final isIn = t.credit > 0 && t.debit == 0;

    return Padding(
      padding: EdgeInsets.fromLTRB(20, 0, 20, MediaQuery.viewInsetsOf(context).bottom + 20),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        Text('Category', style: theme.textTheme.titleLarge?.copyWith(fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(
          '${t.description.isEmpty ? t.category : t.description}\n'
          '${shortDayFmt.format(t.date)} · ${isIn ? '+' : '−'}${inr(isIn ? t.credit : t.debit, paise: true)}',
          style: theme.textTheme.bodyMedium?.copyWith(color: theme.colorScheme.onSurfaceVariant),
        ),
        const SizedBox(height: 16),
        DropdownButtonFormField<String>(
          initialValue: _category,
          isExpanded: true,
          decoration: const InputDecoration(labelText: 'Category'),
          items: [
            for (final c in categories)
              DropdownMenuItem(
                value: c,
                child: Row(children: [
                  Icon(categoryStyle(c).icon, size: 18, color: categoryStyle(c).color),
                  const SizedBox(width: 8),
                  Flexible(child: Text(c, overflow: TextOverflow.ellipsis)),
                ]),
              ),
          ],
          onChanged: (v) => setState(() => _category = v ?? _category),
        ),
        if (payee.isNotEmpty) ...[
          const SizedBox(height: 8),
          CheckboxListTile(
            contentPadding: EdgeInsets.zero,
            value: _all,
            onChanged: (v) => setState(() => _all = v ?? false),
            title: Text(isIn ? 'Always use this for money from this payee' : 'Always use this for this payee'),
            subtitle: Text(others.isEmpty
                ? 'Saved as a rule in your sheet, so future entries from $payee get it too.'
                : 'Also changes ${others.length} earlier ${others.length == 1 ? 'entry' : 'entries'} '
                    'and is saved as a rule in your sheet for future ones.'),
          ),
        ],
        const SizedBox(height: 12),
        FilledButton(
          onPressed: _saving || (_category == t.category && !(_all && others.any((o) => o.category != _category)))
              ? null
              : () async {
                  setState(() => _saving = true);
                  await d.changeCategory(t, _category, applyToPayee: _all && payee.isNotEmpty);
                  if (context.mounted) Navigator.pop(context);
                },
          child: const Text('Save'),
        ),
      ]),
    );
  }
}
