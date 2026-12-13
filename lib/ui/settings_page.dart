import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../auth/oauth_flow.dart';

import '../auth/google_auth.dart';
import '../config.dart';
import '../data/db.dart';
import '../data/sync.dart';
import '../data/tracker_sheet.dart' show sheetLink;

import 'package:url_launcher/url_launcher.dart';

import 'app_data.dart';
import 'format.dart';
import 'import_page.dart';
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
                child: Column(
                  children: [
                    ListTile(
                      leading: const Icon(Icons.account_circle_outlined),
                      title: Text(d.auth.signedIn ? (d.auth.label ?? 'Signed in') : 'Not signed in'),
                      subtitle: Text(
                        AppConfig.isShare
                            ? 'Used only for the tracker sheet this app makes in your Drive. It can\'t see your other files.'
                            : 'Used only to read and append to your tracker sheet.',
                      ),
                    ),
                    if (!AppConfig.isShare || !d.auth.hasBuiltInClient)
                      ListTile(
                        leading: const Icon(Icons.key_outlined),
                        title: const Text('Google sign-in client'),
                        subtitle: Text(
                          d.auth.clientId == null
                              ? 'Not set. Add your Desktop OAuth client ID and secret.'
                              : d.auth.usingOwnClient
                              ? '${_shortId(d.auth.clientId!)} (yours${d.auth.hasBuiltInClient ? ', instead of the built-in one' : ''})'
                              : 'Built into the app. Tap to use a different one.',
                        ),
                        trailing: const Icon(Icons.edit_outlined),
                        onTap: () => _editClient(context, d),
                      ),
                    if (d.auth.signInPending && !d.auth.signedIn)
                      ListTile(
                        leading: const Icon(Icons.content_paste_go),
                        title: const Text('Finish sign-in'),
                        subtitle: const Text(
                          'If the browser said "can\'t be reached", copy its address and paste it here.',
                        ),
                        trailing: const Icon(Icons.chevron_right),
                        onTap: () => _finishSignIn(context, d),
                      ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
                      child: Align(
                        alignment: Alignment.centerRight,
                        child: d.auth.signedIn
                            ? OutlinedButton(
                                onPressed: () async {
                                  await d.auth.signOut();
                                  // Another account has its own tracker; it is found again on sign-in.
                                  if (AppConfig.isShare) await d.db.setSetting(SettingKey.sheetId, null);
                                },
                                child: const Text('Sign out'),
                              )
                            : FilledButton.icon(
                                icon: const Icon(Icons.login),
                                label: const Text('Sign in with Google'),
                                onPressed: () => _signIn(context, d),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
              const SectionTitle('Sheet'),
              SectionCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Column(
                  children: [
                    if (AppConfig.isShare)
                      ListTile(
                        leading: const Icon(Icons.table_chart_outlined),
                        title: const Text(AppConfig.trackerTitle),
                        subtitle: Text(
                          sheetId.isNotEmpty
                              ? 'In your Google Drive. Tap to open it.'
                              : 'Made in your Google Drive when you sign in.',
                        ),
                        trailing: sheetId.isNotEmpty ? const Icon(Icons.open_in_new) : null,
                        onTap: sheetId.isEmpty
                            ? null
                            : () => launchUrl(Uri.parse(sheetLink(sheetId)), mode: LaunchMode.externalApplication),
                      )
                    else
                      ListTile(
                        leading: const Icon(Icons.table_chart_outlined),
                        title: const Text('Sheet ID'),
                        subtitle: Text(
                          sheetId.isNotEmpty
                              ? sheetId
                              : AppConfig.defaultSheetId.isNotEmpty
                              ? 'Using the ID built into this app'
                              : 'Not set',
                        ),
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
                  ],
                ),
              ),
              const SectionTitle('Bank statements'),
              SectionCard(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: ListTile(
                  leading: const Icon(Icons.upload_file),
                  title: const Text('Import a statement'),
                  subtitle: const Text('Excel, CSV or PDF from your bank. Entries already here are skipped.'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ImportPage())),
                ),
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
    final base = last == null
        ? 'Never synced'
        : 'Last synced ${dayFmt.format(last)} ${TimeOfDay.fromDateTime(last).format24()}';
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
    } on OAuthFlowError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Sign-in didn\'t finish: $e')));
    }
  }

  Future<void> _finishSignIn(BuildContext context, AppData d) async {
    final messenger = ScaffoldMessenger.of(context);
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Finish sign-in'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text(
              'In Chrome, tap the address bar on the "can\'t be reached" page, copy the whole address, and paste it here.',
            ),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              maxLines: 3,
              minLines: 1,
              decoration: InputDecoration(
                hintText: 'http://127.0.0.1:…/?state=…&code=…',
                suffixIcon: IconButton(
                  tooltip: 'Paste',
                  icon: const Icon(Icons.content_paste),
                  onPressed: () async {
                    final data = await Clipboard.getData(Clipboard.kTextPlain);
                    if (data?.text != null) c.text = data!.text!;
                  },
                ),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(ctx, c.text), child: const Text('Finish')),
        ],
      ),
    );
    if (v == null) return;
    try {
      await d.auth.finishSignIn(v);
      await d.sync.sync(interactive: true);
    } on OAuthFlowError catch (e) {
      messenger.showSnackBar(SnackBar(content: Text(e.message)));
    } on Object catch (e) {
      messenger.showSnackBar(SnackBar(content: Text('Sign-in didn\'t finish: $e')));
    }
  }

  String _shortId(String id) {
    final cut = id.indexOf('-');
    final head = cut > 0 ? id.substring(0, cut) : id;
    return head.length > 6 ? 'Client ${head.substring(0, 6)}… set' : 'Client set';
  }

  Future<void> _editClient(BuildContext context, AppData d) async {
    final id = TextEditingController(text: d.auth.usingOwnClient ? d.auth.clientId ?? '' : '');
    final secret = TextEditingController();
    final result = await showDialog<OAuthClient?>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Google sign-in client'),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '${d.auth.hasBuiltInClient ? 'Optional: this app already has a client built in. Only fill this in to use a different one. ' : ''}'
                'From Google Cloud, Clients, your Desktop app client. '
                'You can also paste the whole downloaded JSON into the first box.',
              ),
              const SizedBox(height: 12),
              TextField(
                controller: id,
                maxLines: 3,
                minLines: 1,
                decoration: const InputDecoration(labelText: 'Client ID'),
              ),
              const SizedBox(height: 8),
              TextField(
                controller: secret,
                obscureText: true,
                decoration: const InputDecoration(labelText: 'Client secret'),
              ),
            ],
          ),
        ),
        actions: [
          if (d.auth.usingOwnClient)
            TextButton(
              onPressed: () => Navigator.pop(ctx, const OAuthClient('', '')),
              child: Text(d.auth.hasBuiltInClient ? 'Use built-in' : 'Remove'),
            ),
          TextButton(onPressed: () => Navigator.pop(ctx), child: const Text('Cancel')),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, OAuthClient.parse(id.text, secret.text)),
            child: const Text('Save'),
          ),
        ],
      ),
    );
    if (result == null) return;
    await d.auth.setClient(result.id.isEmpty ? null : result);
  }

  Future<void> _editSheetId(BuildContext context, AppData d, String current) async {
    final c = TextEditingController(text: current);
    final v = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Sheet ID'),
        content: TextField(
          controller: c,
          decoration: const InputDecoration(hintText: 'Paste the ID or the whole sheet link'),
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
      builder: (ctx) => ListView(
        shrinkWrap: true,
        children: [
          for (final a in accounts)
            ListTile(title: Text(a), selected: a == d.cardAccount, onTap: () => Navigator.pop(ctx, a)),
        ],
      ),
    );
    if (picked != null) await d.db.setSetting(SettingKey.cardAccount, picked);
  }
}

extension on TimeOfDay {
  String format24() => '${hour.toString().padLeft(2, '0')}:${minute.toString().padLeft(2, '0')}';
}
