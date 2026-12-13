import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';

import '../import/pdf_reader.dart';
import '../import/table_reader.dart';
import '../logic/statement.dart';
import 'app_data.dart';
import 'format.dart';
import 'widgets.dart';

typedef PickedFile = ({String name, Uint8List bytes});

/// Opens a file picker for bank statements. Replaced in tests.
Future<PickedFile?> pickStatementFile() async {
  final f = await FilePicker.pickFile(
    dialogTitle: 'Choose a bank statement',
    type: FileType.custom,
    allowedExtensions: const ['xls', 'xlsx', 'csv', 'txt', 'pdf'],
  );
  if (f == null) return null;
  return (name: f.name, bytes: await f.readAsBytes());
}

/// Reads a bank statement (Excel, CSV or PDF) on the device, shows what's
/// new and what's already in the app, and adds the ticked lines.
class ImportPage extends StatefulWidget {
  const ImportPage({super.key, this.pick = pickStatementFile});

  final Future<PickedFile?> Function() pick;

  @override
  State<ImportPage> createState() => _ImportPageState();
}

const _newAccount = '\u0000new';

class _ImportPageState extends State<ImportPage> {
  bool _busy = false;
  String? _error;
  String? _fileName;
  StatementFormat _format = StatementFormat.excel;
  List<List<Object?>> _table = const [];
  ParsedStatement? _parsed;
  ColumnMap? _manual;
  int? _manualHeader;
  String? _account;
  final _newName = TextEditingController();
  List<ImportCandidate> _lines = const [];
  bool _showDupes = false;

  @override
  void dispose() {
    _newName.dispose();
    super.dispose();
  }

  Future<void> _choose() async {
    setState(() {
      _error = null;
    });
    final PickedFile? f;
    try {
      f = await widget.pick();
    } on Object catch (e) {
      setState(() => _error = 'Could not open the file: $e');
      return;
    }
    if (f == null || !mounted) return;
    setState(() {
      _busy = true;
      _fileName = f!.name;
      _parsed = null;
      _manual = null;
      _manualHeader = null;
      _lines = const [];
    });
    try {
      final isPdf =
          f.name.toLowerCase().endsWith('.pdf') ||
          (f.bytes.length > 4 && String.fromCharCodes(f.bytes.sublist(0, 4)) == '%PDF');
      _format = isPdf ? StatementFormat.pdf : StatementFormat.excel;
      _table = isPdf ? await readPdfTable(f.bytes, askPassword: _askPassword) : readTable(f.bytes);
      _parse();
    } on PdfLockedError {
      _error = 'The PDF stayed locked, so nothing was read.';
    } on PdfReadError catch (e) {
      _error = e.message;
    } on TableReadError catch (e) {
      _error = e.message;
    } on Object catch (e) {
      _error = 'Could not read this file: $e';
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// Asks for the PDF's password each time. It goes to the PDF reader only
  /// and is not kept anywhere.
  Future<String?> _askPassword({required bool wrong}) async {
    if (!mounted) return null;
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => AlertDialog(
        title: Text(wrong ? 'Wrong password, try again' : 'This PDF is locked'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'Enter the statement\'s password. Banks usually say what it is in the email that '
              'brought the statement. It is used only to open this file and is not saved.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              autofocus: true,
              obscureText: true,
              enableSuggestions: false,
              autocorrect: false,
              decoration: const InputDecoration(labelText: 'PDF password'),
              onSubmitted: (v) => Navigator.pop(ctx, v),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Open')),
        ],
      ),
    );
    c.dispose();
    return v;
  }

  void _parse() {
    final p = parseStatement(_table, map: _manual, headerRow: _manualHeader);
    _parsed = p;
    final d = AppScope.of(context);
    final accounts = d.bankAccounts;
    _account ??= guessAccount(accounts, bank: p.bank, last4: p.accountLast4) ?? (accounts.isEmpty ? _newAccount : null);
    if (_newName.text.isEmpty) _newName.text = suggestAccountName(bank: p.bank, last4: p.accountLast4);
    _classify();
  }

  String? get _accountName {
    final a = _account;
    if (a == null) return null;
    if (a == _newAccount) {
      final n = _newName.text.trim();
      return n.isEmpty ? null : n;
    }
    return a;
  }

  void _classify() {
    final p = _parsed;
    final acct = _accountName;
    if (p == null || acct == null) {
      _lines = const [];
      return;
    }
    _lines = classify(p.entries, account: acct, known: AppScope.of(context).knownTxns, format: _format);
  }

  Future<void> _add() async {
    final acct = _accountName;
    if (acct == null) return;
    setState(() => _busy = true);
    final d = AppScope.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final nav = Navigator.of(context);
    try {
      final r = await d.importStatement(_lines, account: acct, bank: _parsed?.bank, format: _format);
      final skipped = _lines.length - r.added - r.updated;
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${r.added} new, $skipped skipped as duplicates'
            '${r.updated > 0 ? ', ${r.updated} updated with the fuller Excel text' : ''}.',
          ),
        ),
      );
      nav.pop();
    } on Object catch (e) {
      setState(() {
        _busy = false;
        _error = 'Could not add the entries: $e';
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final p = _parsed;
    final fresh = _lines.where((l) => l.kind == MatchKind.fresh).length;
    final maybe = _lines.where((l) => l.kind == MatchKind.maybe).length;
    final dupes = _lines.where((l) => l.kind == MatchKind.duplicate).toList();
    final picked = _lines.where((l) => l.selected && l.kind != MatchKind.duplicate).length;
    final replacing = dupes.where((l) => l.replaces != null).length;

    return Scaffold(
      appBar: AppBar(title: const Text('Import a statement')),
      bottomNavigationBar: _lines.isEmpty
          ? null
          : SafeArea(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 12),
                child: FilledButton(
                  onPressed: _busy || (picked == 0 && replacing == 0) ? null : _add,
                  child: Text(
                    picked == 0 && replacing > 0
                        ? 'Update $replacing entries'
                        : 'Add $picked ${picked == 1 ? 'entry' : 'entries'}',
                  ),
                ),
              ),
            ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
        children: [
          SectionCard(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Pick a statement downloaded from your bank: Excel (.xls, .xlsx), CSV or PDF. '
                  'It is read on this phone. Entries already in the app are skipped, even if '
                  'statements overlap.',
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    FilledButton.tonalIcon(
                      icon: const Icon(Icons.upload_file),
                      label: Text(_fileName == null ? 'Choose file' : 'Choose another'),
                      onPressed: _busy ? null : _choose,
                    ),
                    const SizedBox(width: 12),
                    if (_fileName != null)
                      Expanded(
                        child: Text(_fileName!, overflow: TextOverflow.ellipsis, style: theme.textTheme.bodySmall),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (_busy)
            const Padding(
              padding: EdgeInsets.all(24),
              child: Center(child: CircularProgressIndicator()),
            ),
          if (_error != null)
            Padding(
              padding: const EdgeInsets.only(top: 12),
              child: Text(_error!, style: TextStyle(color: theme.colorScheme.error)),
            ),
          if (p != null && !_busy) ...[
            if (p.needsMapping || p.entries.isEmpty) _mapping(context, p),
            if (!p.needsMapping) ...[const SectionTitle('Account'), _accountPicker(context)],
            if (_lines.isNotEmpty) ...[
              SectionTitle('$fresh new · ${dupes.length} already in the app${maybe > 0 ? ' · $maybe to check' : ''}'),
              if (maybe > 0)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Text(
                    'Lines marked "check" have the same amount as an entry a day apart, or on the same day with another name. '
                    'They are left out unless you tick them.',
                    style: theme.textTheme.bodySmall,
                  ),
                ),
              SectionCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    for (final l in _lines)
                      if (l.kind != MatchKind.duplicate) _lineTile(context, l),
                    if (fresh + maybe == 0) const ListTile(title: Text('Nothing new in this statement.')),
                  ],
                ),
              ),
              if (dupes.isNotEmpty)
                TextButton(
                  onPressed: () => setState(() => _showDupes = !_showDupes),
                  child: Text(
                    _showDupes ? 'Hide entries already in the app' : 'Show ${dupes.length} entries already in the app',
                  ),
                ),
              if (_showDupes)
                SectionCard(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  child: Column(children: [for (final l in dupes) _lineTile(context, l)]),
                ),
            ],
          ],
        ],
      ),
    );
  }

  Widget _lineTile(BuildContext context, ImportCandidate l) {
    final theme = Theme.of(context);
    final e = l.entry;
    final isIn = e.credit > 0;
    final amount = '${isIn ? '+' : '−'}${inr(e.amount, paise: true)}';
    final sub = [
      shortDayFmt.format(e.date),
      if (l.kind == MatchKind.maybe && l.match != null)
        'check: ${shortDayFmt.format(l.match!.date)} ${l.match!.description}',
      if (l.kind == MatchKind.duplicate) l.replaces != null ? 'already in, will take the Excel text' : 'already in',
    ].join(' · ');
    return CheckboxListTile(
      value: l.kind == MatchKind.duplicate ? false : l.selected,
      onChanged: l.kind == MatchKind.duplicate ? null : (v) => setState(() => l.selected = v ?? false),
      controlAffinity: ListTileControlAffinity.leading,
      dense: true,
      title: Text(e.description, maxLines: 2, overflow: TextOverflow.ellipsis),
      subtitle: Text(sub, maxLines: 2, overflow: TextOverflow.ellipsis),
      secondary: Text(
        amount,
        style: theme.textTheme.bodyMedium?.copyWith(
          fontWeight: FontWeight.w600,
          color: isIn ? Colors.green.shade700 : null,
        ),
      ),
    );
  }

  Widget _accountPicker(BuildContext context) {
    final d = AppScope.of(context);
    final accounts = d.bankAccounts;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DropdownButtonFormField<String>(
            initialValue: _account,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Add to account'),
            items: [
              for (final a in accounts) DropdownMenuItem(value: a, child: Text(a)),
              const DropdownMenuItem(value: _newAccount, child: Text('New account…')),
            ],
            onChanged: (v) => setState(() {
              _account = v;
              _classify();
            }),
          ),
          if (_account == _newAccount) ...[
            const SizedBox(height: 8),
            TextField(
              controller: _newName,
              decoration: const InputDecoration(
                labelText: 'Account name',
                helperText: 'Bank and the last 4 digits, like "HDFC 1234".',
              ),
              onChanged: (_) => setState(_classify),
            ),
          ],
        ],
      ),
    );
  }

  /// Shown when the columns weren't recognised: pick them by hand.
  Widget _mapping(BuildContext context, ParsedStatement p) {
    final theme = Theme.of(context);
    var headerRow = _manualHeader ?? p.headerRow;
    if (headerRow < 0) headerRow = _widestRow();
    final header = headerRow >= 0 && headerRow < _table.length ? _table[headerRow] : const <Object?>[];
    final names = [
      for (var i = 0; i < header.length; i++)
        header[i] == null || header[i].toString().trim().isEmpty ? 'Column ${i + 1}' : header[i].toString().trim(),
    ];
    final m = _manual ?? p.map;
    int? pick(int? Function(ColumnMap) f) => m == null ? null : f(m);

    Widget field(String label, int? value, void Function(int?) set, {bool optional = true}) =>
        DropdownButtonFormField<int?>(
          initialValue: value != null && value < names.length ? value : null,
          isExpanded: true,
          decoration: InputDecoration(labelText: label),
          items: [
            if (optional) const DropdownMenuItem<int?>(value: null, child: Text('None')),
            for (var i = 0; i < names.length; i++) DropdownMenuItem<int?>(value: i, child: Text(names[i])),
          ],
          onChanged: set,
        );

    void update(ColumnMap Function(ColumnMap) f) {
      final base = _manual ?? p.map ?? const ColumnMap(date: 0, narration: 1);
      setState(() {
        _manual = f(base);
        _manualHeader = headerRow;
        _parse();
      });
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SectionTitle('Match the columns'),
        Text(
          p.entries.isEmpty && !p.needsMapping
              ? 'No entries were found with these columns. Check them below.'
              : 'This statement\'s layout wasn\'t recognised. Say which column holds what.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        SectionCard(
          child: Column(
            children: [
              field('Header row', headerRow, (v) {
                setState(() {
                  _manualHeader = v ?? 0;
                  _manual = null;
                  _parse();
                });
              }, optional: false),
              field('Date', pick((m) => m.date), (v) => update((m) => m.copyWith(date: v ?? 0)), optional: false),
              field(
                'Description',
                pick((m) => m.narration),
                (v) => update((m) => m.copyWith(narration: v ?? 1)),
                optional: false,
              ),
              field(
                'Money out (debit)',
                pick((m) => m.debit),
                (v) => update((m) => m.copyWith(debit: () => v, amount: () => null)),
              ),
              field(
                'Money in (credit)',
                pick((m) => m.credit),
                (v) => update((m) => m.copyWith(credit: () => v, amount: () => null)),
              ),
              field(
                'Or one amount column',
                pick((m) => m.amount),
                (v) => update((m) => m.copyWith(amount: () => v, debit: () => null, credit: () => null)),
              ),
              field('Balance', pick((m) => m.balance), (v) => update((m) => m.copyWith(balance: () => v))),
            ],
          ),
        ),
      ],
    );
  }

  /// Without a header, the row with the most filled cells is a good guess.
  int _widestRow() {
    var best = -1, bestCount = 0;
    for (var i = 0; i < _table.length && i < 60; i++) {
      final n = _table[i].where((c) => c != null && c.toString().trim().isNotEmpty).length;
      if (n > bestCount) {
        best = i;
        bestCount = n;
      }
    }
    return best;
  }
}
