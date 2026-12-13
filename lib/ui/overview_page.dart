import 'package:material_ui/material_ui.dart';

import '../config.dart';
import '../logic/finance.dart';
import 'app_data.dart';
import 'format.dart';
import 'import_page.dart';
import 'settings_page.dart';
import 'widgets.dart';

class OverviewPage extends StatelessWidget {
  const OverviewPage({super.key, required this.onOpen});

  /// Switches the shell to another tab (1 spending, 2 card, 3 loans).
  final ValueChanged<int> onOpen;

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final today = DateTime.now();
    final month = Period.of(PeriodKind.month, today);
    final monthSpend = spendByCategory(d.movements, month).values.fold(0.0, (s, v) => s + v);
    final monthBudget = d.budgets.values.fold(0.0, (s, v) => s + v);
    final activeLoans = d.loans.where((l) => l.amountLeft > 0).toList();
    final emiLeft = activeLoans.fold(0.0, (s, l) => s + l.amountLeft);
    final limit = d.cardLimit;

    return ListView(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 96),
      children: [
        // Hero: total across bank accounts.
        Container(
          padding: const EdgeInsets.all(22),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: LinearGradient(
              colors: [scheme.primary, Color.lerp(scheme.primary, scheme.tertiary, 0.6)!],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'In your bank accounts',
                style: theme.textTheme.bodyMedium?.copyWith(color: scheme.onPrimary.withValues(alpha: 0.85)),
              ),
              const SizedBox(height: 6),
              Text(
                inr(d.totalBank, paise: true),
                style: theme.textTheme.headlineMedium?.copyWith(color: scheme.onPrimary, fontWeight: FontWeight.w800),
              ),
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 8,
                children: [
                  _Pill(
                    icon: Icons.shopping_cart_outlined,
                    text: monthBudget > 0
                        ? 'Spent ${inr(monthSpend)} of ${inr(monthBudget)} this month'
                        : 'Spent ${inr(monthSpend)} this month',
                    onTap: () => onOpen(1),
                  ),
                  if (activeLoans.isNotEmpty)
                    _Pill(icon: Icons.event_repeat, text: 'EMIs left ${inr(emiLeft)}', onTap: () => onOpen(3)),
                ],
              ),
            ],
          ),
        ),
        SectionTitle('Accounts', trailing: Text('last 30 days', style: theme.textTheme.bodySmall)),
        if (d.bankAccounts.isEmpty)
          const _GetStarted()
        else
          ...d.bankAccounts.map(
            (a) => Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: _AccountCard(account: a),
            ),
          ),
        const SectionTitle('Credit card'),
        SectionCard(
          onTap: () => onOpen(2),
          child: limit == null
              ? Row(
                  children: [
                    const Icon(Icons.credit_card),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text('Used ${inr(d.cardUsed)}. Add your credit limit to see how close you are to 30%.'),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                )
              : _CardSummary(used: d.cardUsed, limit: limit, warnPct: d.cardWarnPct, dueDay: d.cardDueDay),
        ),
      ],
    );
  }
}

class _Pill extends StatelessWidget {
  const _Pill({required this.icon, required this.text, this.onTap});
  final IconData icon;
  final String text;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final on = Theme.of(context).colorScheme.onPrimary;
    return Material(
      color: on.withValues(alpha: 0.16),
      borderRadius: BorderRadius.circular(30),
      child: InkWell(
        borderRadius: BorderRadius.circular(30),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 16, color: on),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  text,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(color: on, fontWeight: FontWeight.w600, fontSize: 13),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _AccountCard extends StatelessWidget {
  const _AccountCard({required this.account});
  final String account;

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context);
    final theme = Theme.of(context);
    final eod = d.eod[account] ?? const {};
    final series = dailySeries(eod, DateTime.now(), 30);
    final latest = d.latest[account];
    final known = series.map((p) => p.balance).whereType<double>().toList();
    final change = known.length >= 2 ? known.last - known.first : null;
    final style = categoryStyle(account);
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              CategoryAvatar(icon: Icons.account_balance, color: style.color),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(account, style: theme.textTheme.titleSmall?.copyWith(fontWeight: FontWeight.w700)),
                    Text(
                      latest == null ? 'No balance yet' : 'as of ${dayFmt.format(latest.asOf)}',
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    latest == null ? '—' : inr(latest.balance, paise: true),
                    style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w800),
                  ),
                  if (change != null && change.abs() >= 1)
                    Text(
                      '${change > 0 ? '+' : '−'}${inr(change.abs())} in 30 days',
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: change > 0 ? const Color(0xFF2E9E6A) : theme.colorScheme.error,
                      ),
                    ),
                ],
              ),
            ],
          ),
          const SizedBox(height: 12),
          Sparkline(values: series.map((p) => p.balance).toList(), color: style.color),
        ],
      ),
    );
  }
}

class _CardSummary extends StatelessWidget {
  const _CardSummary({required this.used, required this.limit, required this.warnPct, required this.dueDay});
  final double used;
  final double limit;
  final double warnPct;
  final int dueDay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final level = cardLevel(used, limit, warnPct: warnPct);
    final color = levelColor(level);
    final due = nextDueDate(DateTime.now(), dueDay);
    final days = due.difference(dayOf(DateTime.now())).inDays;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                '${inr(used)} of ${inr(limit)}',
                style: theme.textTheme.titleMedium?.copyWith(fontWeight: FontWeight.w700),
              ),
            ),
            Text(
              pct(used / limit * 100),
              style: TextStyle(color: color, fontWeight: FontWeight.w800),
            ),
          ],
        ),
        const SizedBox(height: 10),
        ProgressLine(value: used / limit, color: color, marker: warnPct / 100),
        const SizedBox(height: 8),
        Text(
          'Due ${shortDayFmt.format(due)} (${days == 0 ? 'today' : 'in $days days'})',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

Color levelColor(CardLevel l) => switch (l) {
  CardLevel.ok => const Color(0xFF2E9E6A),
  CardLevel.near => const Color(0xFFE59A1C),
  CardLevel.over => const Color(0xFFD64545),
};

/// Shown while there are no transactions: sign in, import a statement, or
/// add an entry by hand.
class _GetStarted extends StatelessWidget {
  const _GetStarted();

  @override
  Widget build(BuildContext context) {
    final d = AppScope.of(context);
    final theme = Theme.of(context);
    return SectionCard(
      child: ListenableBuilder(
        listenable: d.auth,
        builder: (context, _) => Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              AppConfig.isShare
                  ? (d.auth.signedIn
                        ? 'You\'re signed in. Your entries are kept in a sheet called '
                              '"${AppConfig.trackerTitle}" in your Google Drive. Import a bank statement to fill it in.'
                        : 'Sign in with your Google account to start. The app keeps your entries in a sheet '
                              'it makes in your own Google Drive.')
                  : 'No transactions yet. Sync with your sheet, import a statement or add an entry.',
              style: theme.textTheme.bodyMedium,
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                if (AppConfig.isShare && !d.auth.signedIn)
                  FilledButton.icon(
                    icon: const Icon(Icons.login),
                    label: const Text('Sign in with Google'),
                    onPressed: () =>
                        Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const SettingsPage())),
                  ),
                FilledButton.tonalIcon(
                  icon: const Icon(Icons.upload_file),
                  label: const Text('Import a statement'),
                  onPressed: () =>
                      Navigator.of(context).push(MaterialPageRoute<void>(builder: (_) => const ImportPage())),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}
