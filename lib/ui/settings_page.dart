import 'package:material_ui/material_ui.dart';

import '../auth/google_auth.dart';
import '../config.dart';
import '../data/db.dart';
import '../data/sync.dart';
import 'app_data.dart';
import 'format.dart';
import 'widgets.dart';

class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context);
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListenableBuilder(
        listenable: Listenable.merge([d.auth, d.sync]),
        builder: (context, _) {
          final sheetId = d.settings[SettingKey.sheetId] ?? '';
          return ListView(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
            children: [
              const SectionTitle('Google account'),
              SectionCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  ListTile(
                    leading: const Icon(Icons.account_circle_outlined),
                    title: Text(d.auth.signedIn ? (d.auth.label ?? 'Signed in') : 'Not signed in'),
                    subtitle: const Text('Used only to read and append to your tracker sheet.'),
                  ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                    child: Align(
                      alignment: Alignment.centerRight,
                      child: d.auth.signedIn
                          ? OutlinedButton(onPressed: d.auth.signOut, child: const Text('Sign out'))
                          : FilledButton.icon(
                              icon: const Icon(Icons.login),
                              label: const Text('Sign in with Google'),
                              onPressed: () => _signIn(context, d),
                            ),
                    ),
                  ),
                ]),
              ),
              const SectionTitle('Sheet'),
              SectionCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(children: [
                  ListTile(
                    leading: const Icon(Icons.table_chart_outlined),
                    title: const Text('Sheet ID'),
                    subtitle: Text(sheetId.isNotEmpty
                        ? sheetId
                        : AppConfig.defaultSheetId.isNotEmpty
                            ? 'Using the ID built into this app'
                            : 'Not set'),
                    trailing: const Icon(Icons.edit_outlined),
                    onTap: () => _editSheetId(context, d, sheetId),
                  ),
                  ListTile(
                    leading: const Icon(Icons.sync),
                    title: Text(_syncLine(d)),
                    subtitle: d.sync.message == null ? null : Text(d.sync.message!),
                    trailing: d.sync.busy
                        ? const SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2))
                        : IconButton(
                            tooltip: 'Sync now',
                            icon: const Icon(Icons.refresh),
                            onPressed: () => d.sync.sync(interactive: true),
                          ),
                  ),
                ]),
              ),
              const SectionTitle('Card account'),
              SectionCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: ListTile(
                  leading: const Icon(Icons.credit_card),
                  title: Text(d.cardAccount ?? 'None found'),
                  subtitle: const Text('The account in your sheet that is the credit card.'),
                  trailing: const Icon(Icons.edit_outlined),
                  onTap: () => _pickCard(context, d),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  String _syncLine(AppData d) {
    final last = d.lastSync;
    final r = d.sync.last;
    final base = last == null ? 'Never synced' : 'Last synced ${dayFmt.format(last)} ${TimeOfDay.fromDateTime(last).format24()}';
    final pending = d.pendingCount;
    return [
      base,
      if (r != null && d.sync.state == SyncState.ok) '${r.pulled} rows, ${r.pushed} added to sheet',
      if (pending > 0) '$pending waiting to sync',
    ].join(' · ');
  }

  Future<void> _signIn(BuildContext context, AppData d) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await d.auth.signIn();
      await d.sync.sync(interactive: true);
    } on AuthConfigError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Sign-in didn\'t finish: $e')));
    }
  }

  Future<void> _editSheetId(BuildContext context, AppData d, String current) async {
    final c = TextEditingController(text: current);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sheet ID'),
        content: TextField(
          controller: c,
          decoration: const InputDecoration(
            hintText: 'Paste the ID or the whole sheet link',
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Save')),
        ],
      ),
    );
    if (v == null) return;
    final m = RegExp(r'/spreadsheets/d/([A-Za-z0-9_-]+)').firstMatch(v);
    await d.db.setSetting(SettingKey.sheetId, (m?.group(1) ?? v).trim());
  }

  Future<void> _pickCard(BuildContext context, AppData d) async {
    final accounts = <String>{...d.bankAccounts, ?d.cardAccount}.toList()..sort();
    final picked = await showModalBottomSheet<String>(
      context: context,
      showDragHandle: true,
      builder: (ctx) => ListView(shrinkWrap: true, children: [
        for (final a in accounts)
          ListTile(title: Text(a), selected: a == d.cardAccount, onTap: () => Navigator.pop(ctx, a)),
      ]),
    );
    if (picked != null) await d.db.setSetting(SettingKey.cardAccount, picked);
  }
}

extension on TimeOfDay {
  String format24() => '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}
